#ifndef FISHHOOK_SAFE_H
#define FISHHOOK_SAFE_H

#include <stddef.h>
#include <stdint.h>
#include "AMStealth.h"

#ifdef __cplusplus
extern "C" {
#endif

struct am_rebinding {
    const char *name;
    void *replacement;
    void **replaced;
};

AM_HIDDEN int am_rebind_symbols(struct am_rebinding rebindings[], size_t rebindings_nel);
AM_HIDDEN const void *am_self_image_base(void);

#ifdef __cplusplus
}
#endif

#endif /* FISHHOOK_SAFE_H */
