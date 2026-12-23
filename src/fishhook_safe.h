#ifndef FISHHOOK_SAFE_H
#define FISHHOOK_SAFE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

struct am_rebinding {
    const char *name;
    void *replacement;
    void **replaced;
};

int am_rebind_symbols(struct am_rebinding rebindings[], size_t rebindings_nel);

#ifdef __cplusplus
}
#endif

#endif /* FISHHOOK_SAFE_H */
