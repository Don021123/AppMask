#include "fishhook_safe.h"

#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <mach/vm_region.h>
#include <os/lock.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>

#ifndef SEG_DATA_CONST
#define SEG_DATA_CONST "__DATA_CONST"
#endif

#ifndef MH_DYLIB_IN_CACHE
#define MH_DYLIB_IN_CACHE 0x80000000
#endif

#ifdef __LP64__
typedef struct mach_header_64 mach_header_t;
typedef struct segment_command_64 segment_command_t;
typedef struct section_64 section_t;
typedef struct nlist_64 nlist_t;
#define LC_SEGMENT_ARCH_DEPENDENT LC_SEGMENT_64
#else
typedef struct mach_header mach_header_t;
typedef struct segment_command segment_command_t;
typedef struct section section_t;
typedef struct nlist nlist_t;
#define LC_SEGMENT_ARCH_DEPENDENT LC_SEGMENT
#endif

struct am_rebindings_entry {
    struct am_rebinding *rebindings;
    size_t rebindings_nel;
    struct am_rebindings_entry *next;
};

static os_unfair_lock g_list_lock = OS_UNFAIR_LOCK_INIT;
static os_unfair_lock g_exec_lock = OS_UNFAIR_LOCK_INIT;
static struct am_rebindings_entry *g_rebindings_head = NULL;

static const void *self_image_base(void) {
    static const void *base = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        Dl_info info;
        if (dladdr((const void *)&self_image_base, &info) && info.dli_fbase) {
            base = info.dli_fbase;
        }
    });
    return base;
}

static int prepend_rebindings(struct am_rebindings_entry **head,
                              struct am_rebinding rebindings[],
                              size_t nel) {
    struct am_rebindings_entry *new_entry = (struct am_rebindings_entry *)malloc(sizeof(struct am_rebindings_entry));
    if (!new_entry) return -1;

    new_entry->rebindings = (struct am_rebinding *)malloc(sizeof(struct am_rebinding) * nel);
    if (!new_entry->rebindings) {
        free(new_entry);
        return -1;
    }

    memcpy(new_entry->rebindings, rebindings, sizeof(struct am_rebinding) * nel);
    new_entry->rebindings_nel = nel;
    new_entry->next = *head;
    *head = new_entry;
    return 0;
}

static vm_prot_t get_vm_protection(void *addr) {
    vm_address_t address = (vm_address_t)(uintptr_t)addr;
    vm_size_t size = 0;
    vm_region_basic_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_BASIC_INFO_COUNT_64;
    mach_port_t object_name = MACH_PORT_NULL;

    kern_return_t kr = vm_region_64(mach_task_self(),
                                    &address,
                                    &size,
                                    VM_REGION_BASIC_INFO_64,
                                    (vm_region_info_t)&info,
                                    &count,
                                    &object_name);
    if (kr != KERN_SUCCESS) {
        return VM_PROT_NONE;
    }
    return info.protection;
}

static void perform_rebinding_with_section(struct am_rebindings_entry *rebindings,
                                           section_t *section,
                                           intptr_t slide,
                                           nlist_t *symtab,
                                           uint32_t nsyms,
                                           char *strtab,
                                           uint32_t strsize,
                                           uint32_t *indirect_symtab,
                                           uint32_t nindirectsyms) {
    if (!section || section->size == 0) return;

    uint32_t first_indirect = section->reserved1;
    uint32_t count = (uint32_t)(section->size / sizeof(void *));
    if (first_indirect >= nindirectsyms) return;
    if (count > nindirectsyms - first_indirect) {
        count = nindirectsyms - first_indirect;
    }

    uint32_t *indirect_symbol_indices = indirect_symtab + first_indirect;
    void **indirect_symbol_bindings = (void **)((uintptr_t)slide + (uintptr_t)section->addr);

    bool prot_checked = false;
    bool prot_changed = false;
    vm_prot_t old_prot = VM_PROT_NONE;
    vm_address_t page_start = 0;
    vm_size_t page_len = 0;

    for (uint32_t i = 0; i < count; i++) {
        uint32_t symtab_index = indirect_symbol_indices[i];
        if (symtab_index == INDIRECT_SYMBOL_ABS ||
            symtab_index == INDIRECT_SYMBOL_LOCAL ||
            symtab_index == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
            continue;
        }
        if (symtab_index >= nsyms) continue;

        uint32_t strtab_offset = symtab[symtab_index].n_un.n_strx;
        if (strtab_offset >= strsize) continue;

        char *symbol_name = strtab + strtab_offset;
        if (!symbol_name[0] || !symbol_name[1]) continue;

        struct am_rebindings_entry *cur = rebindings;
        while (cur) {
            for (size_t j = 0; j < cur->rebindings_nel; j++) {
                if (strcmp(&symbol_name[1], cur->rebindings[j].name) == 0) {
                    if (!prot_checked) {
                        prot_checked = true;
                        old_prot = get_vm_protection((void *)indirect_symbol_bindings);
                        if ((old_prot & VM_PROT_WRITE) == 0) {
                            uintptr_t mask = (uintptr_t)vm_page_size - 1;
                            uintptr_t start = (uintptr_t)indirect_symbol_bindings;
                            uintptr_t end = start + (uintptr_t)section->size;
                            page_start = (vm_address_t)(start & ~mask);
                            page_len = (vm_size_t)(((end - page_start) + mask) & ~mask);

                            kern_return_t kr = vm_protect(mach_task_self(),
                                                          page_start,
                                                          page_len,
                                                          FALSE,
                                                          VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
                            if (kr != KERN_SUCCESS) {
                                return;
                            }
                            prot_changed = true;
                        }
                    }

                    if (cur->rebindings[j].replaced != NULL &&
                        *(cur->rebindings[j].replaced) == NULL &&
                        indirect_symbol_bindings[i] != cur->rebindings[j].replacement) {
                        *(cur->rebindings[j].replaced) = indirect_symbol_bindings[i];
                    }
                    indirect_symbol_bindings[i] = cur->rebindings[j].replacement;
                    goto symbol_loop;
                }
            }
            cur = cur->next;
        }
    symbol_loop:;
    }

    if (prot_changed && old_prot != VM_PROT_NONE) {
        vm_protect(mach_task_self(), page_start, page_len, FALSE, old_prot);
    }
}

static void rebind_symbols_for_image(struct am_rebindings_entry *rebindings,
                                     const struct mach_header *header,
                                     intptr_t slide) {
    if (!header || !rebindings) return;
    if ((const void *)header == self_image_base()) return;
    if ((header->flags & MH_DYLIB_IN_CACHE) != 0) return;

    // dladdr 在执行锁外调用，避免与 dyld 内部锁产生 AB-BA 死锁
    Dl_info info;
    if (dladdr(header, &info) == 0) return;

    os_unfair_lock_lock(&g_exec_lock);

    segment_command_t *linkedit_segment = NULL;
    struct symtab_command *symtab_cmd = NULL;
    struct dysymtab_command *dysymtab_cmd = NULL;

    uintptr_t cur = (uintptr_t)header + sizeof(mach_header_t);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *cmd = (struct load_command *)cur;
        if (cmd->cmd == LC_SEGMENT_ARCH_DEPENDENT) {
            segment_command_t *seg = (segment_command_t *)cmd;
            if (strcmp(seg->segname, SEG_LINKEDIT) == 0) {
                linkedit_segment = seg;
            }
        } else if (cmd->cmd == LC_SYMTAB) {
            symtab_cmd = (struct symtab_command *)cmd;
        } else if (cmd->cmd == LC_DYSYMTAB) {
            dysymtab_cmd = (struct dysymtab_command *)cmd;
        }
        cur += cmd->cmdsize;
    }

    if (!symtab_cmd || !dysymtab_cmd || !linkedit_segment || !dysymtab_cmd->nindirectsyms) {
        os_unfair_lock_unlock(&g_exec_lock);
        return;
    }

    uintptr_t linkedit_base = (uintptr_t)slide + (uintptr_t)linkedit_segment->vmaddr - (uintptr_t)linkedit_segment->fileoff;
    nlist_t *symtab = (nlist_t *)(linkedit_base + symtab_cmd->symoff);
    char *strtab = (char *)(linkedit_base + symtab_cmd->stroff);
    uint32_t *indirect_symtab = (uint32_t *)(linkedit_base + dysymtab_cmd->indirectsymoff);

    cur = (uintptr_t)header + sizeof(mach_header_t);
    for (uint32_t i = 0; i < header->ncmds; i++) {
        struct load_command *cmd = (struct load_command *)cur;
        if (cmd->cmd == LC_SEGMENT_ARCH_DEPENDENT) {
            segment_command_t *seg = (segment_command_t *)cmd;
            if (strcmp(seg->segname, SEG_DATA) == 0 ||
                strcmp(seg->segname, SEG_DATA_CONST) == 0 ||
                strcmp(seg->segname, "__AUTH_CONST") == 0) {
                for (uint32_t j = 0; j < seg->nsects; j++) {
                    section_t *sect = (section_t *)(cur + sizeof(segment_command_t)) + j;
                    uint32_t type = sect->flags & SECTION_TYPE;
                    if (type == S_LAZY_SYMBOL_POINTERS || type == S_NON_LAZY_SYMBOL_POINTERS) {
                        perform_rebinding_with_section(rebindings,
                                                       sect,
                                                       slide,
                                                       symtab,
                                                       symtab_cmd->nsyms,
                                                       strtab,
                                                       symtab_cmd->strsize,
                                                       indirect_symtab,
                                                       dysymtab_cmd->nindirectsyms);
                    }
                }
            }
        }
        cur += cmd->cmdsize;
    }

    os_unfair_lock_unlock(&g_exec_lock);
}

static void _rebind_symbols_for_image(const struct mach_header *header, intptr_t slide) {
    os_unfair_lock_lock(&g_list_lock);
    struct am_rebindings_entry *head = g_rebindings_head;
    os_unfair_lock_unlock(&g_list_lock);

    rebind_symbols_for_image(head, header, slide);
}

int am_rebind_symbols(struct am_rebinding rebindings[], size_t rebindings_nel) {
    if (!rebindings || rebindings_nel == 0) return 0;

    // 提前初始化自身镜像基址
    (void)self_image_base();

    os_unfair_lock_lock(&g_list_lock);
    int retval = prepend_rebindings(&g_rebindings_head, rebindings, rebindings_nel);
    bool is_first = (retval == 0 && g_rebindings_head && g_rebindings_head->next == NULL);
    os_unfair_lock_unlock(&g_list_lock);

    if (retval < 0) return retval;

    if (is_first) {
        _dyld_register_func_for_add_image(_rebind_symbols_for_image);
    } else {
        uint32_t c = _dyld_image_count();
        for (uint32_t i = 0; i < c; i++) {
            _rebind_symbols_for_image(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
        }
    }
    return retval;
}
