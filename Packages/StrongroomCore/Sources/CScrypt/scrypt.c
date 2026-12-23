// scrypt, written from RFC 7914 for Strongroom. PBKDF2-HMAC-SHA256 comes from CommonCrypto;
// Salsa20/8, BlockMix and ROMix are implemented here. Verified against the RFC's test vectors
// and Python's hashlib.scrypt (see StrongroomCoreTests).

#include "strongroom_scrypt.h"

#include <CommonCrypto/CommonCryptoError.h>
#include <CommonCrypto/CommonKeyDerivation.h>
#include <stdlib.h>
#include <string.h>

static inline uint32_t rotl(uint32_t a, int b) { return (a << b) | (a >> (32 - b)); }

static inline uint32_t le32dec(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void le32enc(uint8_t *p, uint32_t x) {
    p[0] = (uint8_t)x; p[1] = (uint8_t)(x >> 8); p[2] = (uint8_t)(x >> 16); p[3] = (uint8_t)(x >> 24);
}

static void wipe(void *p, size_t n) {
    if (p && n) memset_s(p, n, 0, n);
}

/// Salsa20/8 core, in place on 16 words.
static void salsa20_8(uint32_t B[16]) {
    uint32_t x[16];
    memcpy(x, B, sizeof(x));
    for (int i = 0; i < 8; i += 2) {
        x[ 4] ^= rotl(x[ 0] + x[12],  7); x[ 8] ^= rotl(x[ 4] + x[ 0],  9);
        x[12] ^= rotl(x[ 8] + x[ 4], 13); x[ 0] ^= rotl(x[12] + x[ 8], 18);
        x[ 9] ^= rotl(x[ 5] + x[ 1],  7); x[13] ^= rotl(x[ 9] + x[ 5],  9);
        x[ 1] ^= rotl(x[13] + x[ 9], 13); x[ 5] ^= rotl(x[ 1] + x[13], 18);
        x[14] ^= rotl(x[10] + x[ 6],  7); x[ 2] ^= rotl(x[14] + x[10],  9);
        x[ 6] ^= rotl(x[ 2] + x[14], 13); x[10] ^= rotl(x[ 6] + x[ 2], 18);
        x[ 3] ^= rotl(x[15] + x[11],  7); x[ 7] ^= rotl(x[ 3] + x[15],  9);
        x[11] ^= rotl(x[ 7] + x[ 3], 13); x[15] ^= rotl(x[11] + x[ 7], 18);
        x[ 1] ^= rotl(x[ 0] + x[ 3],  7); x[ 2] ^= rotl(x[ 1] + x[ 0],  9);
        x[ 3] ^= rotl(x[ 2] + x[ 1], 13); x[ 0] ^= rotl(x[ 3] + x[ 2], 18);
        x[ 6] ^= rotl(x[ 5] + x[ 4],  7); x[ 7] ^= rotl(x[ 6] + x[ 5],  9);
        x[ 4] ^= rotl(x[ 7] + x[ 6], 13); x[ 5] ^= rotl(x[ 4] + x[ 7], 18);
        x[11] ^= rotl(x[10] + x[ 9],  7); x[ 8] ^= rotl(x[11] + x[10],  9);
        x[ 9] ^= rotl(x[ 8] + x[11], 13); x[10] ^= rotl(x[ 9] + x[ 8], 18);
        x[12] ^= rotl(x[15] + x[14],  7); x[13] ^= rotl(x[12] + x[15],  9);
        x[14] ^= rotl(x[13] + x[12], 13); x[15] ^= rotl(x[14] + x[13], 18);
    }
    for (int i = 0; i < 16; i++) B[i] += x[i];
    wipe(x, sizeof(x));
}

/// BlockMix with Salsa20/8: B is 2r blocks of 16 words, Y is scratch of the same size.
static void blockmix(const uint32_t *B, uint32_t *Y, uint32_t *out, uint32_t r) {
    uint32_t X[16];
    memcpy(X, &B[(2 * r - 1) * 16], 64);
    for (uint32_t i = 0; i < 2 * r; i++) {
        for (int k = 0; k < 16; k++) X[k] ^= B[i * 16 + k];
        salsa20_8(X);
        memcpy(&Y[i * 16], X, 64);
    }
    // Even blocks first, then odd blocks.
    for (uint32_t i = 0; i < r; i++) {
        memcpy(&out[i * 16], &Y[(2 * i) * 16], 64);
        memcpy(&out[(r + i) * 16], &Y[(2 * i + 1) * 16], 64);
    }
    wipe(X, sizeof(X));
}

static inline uint64_t integerify(const uint32_t *B, uint32_t r) {
    const uint32_t *X = &B[(2 * r - 1) * 16];
    return ((uint64_t)X[1] << 32) | X[0];
}

/// ROMix on one 128 * r byte block, in place.
static void romix(uint8_t *Bbytes, uint32_t r, uint64_t N, uint32_t *V, uint32_t *X, uint32_t *Y, uint32_t *Z) {
    const size_t words = 32 * (size_t)r;
    for (size_t k = 0; k < words; k++) X[k] = le32dec(&Bbytes[4 * k]);
    for (uint64_t i = 0; i < N; i++) {
        memcpy(&V[i * words], X, words * 4);
        blockmix(X, Y, Z, r);
        memcpy(X, Z, words * 4);
    }
    for (uint64_t i = 0; i < N; i++) {
        uint64_t j = integerify(X, r) & (N - 1);
        const uint32_t *Vj = &V[j * words];
        for (size_t k = 0; k < words; k++) X[k] ^= Vj[k];
        blockmix(X, Y, Z, r);
        memcpy(X, Z, words * 4);
    }
    for (size_t k = 0; k < words; k++) le32enc(&Bbytes[4 * k], X[k]);
}

int strongroom_scrypt(const uint8_t *password, size_t password_len,
                      const uint8_t *salt, size_t salt_len,
                      uint64_t N, uint32_t r, uint32_t p,
                      uint8_t *out, size_t out_len) {
    if (N < 2 || (N & (N - 1)) != 0 || r == 0 || p == 0) return -1;
    if ((uint64_t)r * (uint64_t)p >= (1u << 30)) return -1;
    if (N > (SIZE_MAX / 128 / r)) return -1;

    const size_t blockBytes = 128 * (size_t)r;
    const size_t words = 32 * (size_t)r;
    uint8_t *B = malloc(blockBytes * p);
    uint32_t *V = malloc(blockBytes * (size_t)N);
    uint32_t *X = malloc(blockBytes);
    uint32_t *Y = malloc(blockBytes);
    uint32_t *Z = malloc(blockBytes);
    int result = 0;
    if (!B || !V || !X || !Y || !Z) { result = -2; goto done; }

    // An empty password or salt is legal in scrypt; CommonCrypto wants a non-null pointer.
    static const uint8_t empty = 0;
    const char *pw = password_len ? (const char *)password : (const char *)&empty;
    const uint8_t *s = salt_len ? salt : &empty;

    if (CCKeyDerivationPBKDF(kCCPBKDF2, pw, password_len, s, salt_len, kCCPRFHmacAlgSHA256, 1,
                             B, blockBytes * p) != kCCSuccess) { result = -1; goto done; }
    for (uint32_t i = 0; i < p; i++) romix(&B[i * blockBytes], r, N, V, X, Y, Z);
    if (CCKeyDerivationPBKDF(kCCPBKDF2, pw, password_len, B, blockBytes * p, kCCPRFHmacAlgSHA256, 1,
                             out, out_len) != kCCSuccess) { result = -1; goto done; }

done:
    if (B) { wipe(B, blockBytes * p); free(B); }
    if (V) { wipe(V, blockBytes * (size_t)N); free(V); }
    if (X) { wipe(X, blockBytes); free(X); }
    if (Y) { wipe(Y, blockBytes); free(Y); }
    if (Z) { wipe(Z, blockBytes); free(Z); }
    (void)words;
    return result;
}
