#ifndef STRONGROOM_SCRYPT_H
#define STRONGROOM_SCRYPT_H

#include <stddef.h>
#include <stdint.h>

/// scrypt (RFC 7914). N must be a power of two greater than 1; r * p < 2^30.
/// Returns 0 on success, -1 on bad parameters, -2 when memory could not be allocated.
/// Every intermediate buffer is wiped before it is freed.
int strongroom_scrypt(const uint8_t *password, size_t password_len,
                      const uint8_t *salt, size_t salt_len,
                      uint64_t N, uint32_t r, uint32_t p,
                      uint8_t *out, size_t out_len);

#endif
