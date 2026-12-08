/* Adapt the pinned SDK supplicant API to the shared Mbed TLS math. */
#include <mbedtls/bignum.h>
#include <mbedtls/ecp.h>
#include <stdbool.h>
#include <bl_crypto_api.h>
#include <blcrypto_suite/blcrypto_suite_top_config.h>

#if USE_HWCRYPTO
#error "The Mbed TLS supplicant adapter requires the BL808 SDK profile"
#endif

#if defined(BL808_MBEDTLS_HW_P256)
/* The TLS PKA ladder is unblinded. Use the software path for SAE points and
 * scalars, which can derive from the password and local secret. */
int bl808_software_ecp_mul(mbedtls_ecp_group *, mbedtls_ecp_point *,
                          const mbedtls_mpi *, const mbedtls_ecp_point *,
                          int (*)(void *, unsigned char *, size_t), void *);
int bl808_software_ecp_muladd(mbedtls_ecp_group *, mbedtls_ecp_point *,
                             const mbedtls_mpi *, const mbedtls_ecp_point *,
                             const mbedtls_mpi *, const mbedtls_ecp_point *);
#define sae_ecp_mul bl808_software_ecp_mul
#define blcrypto_suite_ecp_muladd bl808_software_ecp_muladd
#else
#define sae_ecp_mul mbedtls_ecp_mul
#define blcrypto_suite_ecp_muladd mbedtls_ecp_muladd
#endif

static int sae_random(void *unused, unsigned char *buffer, size_t length)
{
    (void)unused;
    return os_get_random(buffer, length);
}

#define blcrypto_suite_ecp_mul(group, result, scalar, point, rng, context) \
    sae_ecp_mul(group, result, scalar, point, sae_random, NULL)
#define BLCRYPTO_SUITE_MPI_CHK MBEDTLS_MPI_CHK
#define BLCRYPTO_SUITE_ECP_DP_SECP256R1 MBEDTLS_ECP_DP_SECP256R1

/* The vendor C file only needs the types and operations supplied above. */
#define BLCRYPTO_SUITE_BIGNUM_H
#define BLCRYPTO_SUITE_ECP_H
#define BLCRYPTO_SUITE_HACC_GLUE_H
#define blcrypto_suite_ecp_copy mbedtls_ecp_copy
#define blcrypto_suite_ecp_group mbedtls_ecp_group
#define blcrypto_suite_ecp_group_free mbedtls_ecp_group_free
#define blcrypto_suite_ecp_group_id mbedtls_ecp_group_id
#define blcrypto_suite_ecp_group_init mbedtls_ecp_group_init
#define blcrypto_suite_ecp_group_load mbedtls_ecp_group_load
#define blcrypto_suite_ecp_is_zero mbedtls_ecp_is_zero
#define blcrypto_suite_ecp_point mbedtls_ecp_point
#define blcrypto_suite_ecp_point_cmp mbedtls_ecp_point_cmp
#define blcrypto_suite_ecp_point_free mbedtls_ecp_point_free
#define blcrypto_suite_ecp_point_init mbedtls_ecp_point_init
#define blcrypto_suite_mpi mbedtls_mpi
#define blcrypto_suite_mpi_add_int mbedtls_mpi_add_int
#define blcrypto_suite_mpi_add_mpi mbedtls_mpi_add_mpi
#define blcrypto_suite_mpi_bitlen mbedtls_mpi_bitlen
#define blcrypto_suite_mpi_cmp_int mbedtls_mpi_cmp_int
#define blcrypto_suite_mpi_cmp_mpi mbedtls_mpi_cmp_mpi
#define blcrypto_suite_mpi_copy mbedtls_mpi_copy
#define blcrypto_suite_mpi_div_int mbedtls_mpi_div_int
#define blcrypto_suite_mpi_div_mpi mbedtls_mpi_div_mpi
#define blcrypto_suite_mpi_exp_mod mbedtls_mpi_exp_mod
#define blcrypto_suite_mpi_free mbedtls_mpi_free
#define blcrypto_suite_mpi_get_bit mbedtls_mpi_get_bit
#define blcrypto_suite_mpi_init mbedtls_mpi_init
#define blcrypto_suite_mpi_inv_mod mbedtls_mpi_inv_mod
#define blcrypto_suite_mpi_lset mbedtls_mpi_lset
#define blcrypto_suite_mpi_mod_mpi mbedtls_mpi_mod_mpi
#define blcrypto_suite_mpi_mul_mpi mbedtls_mpi_mul_mpi
#define blcrypto_suite_mpi_read_binary mbedtls_mpi_read_binary
#define blcrypto_suite_mpi_shift_r mbedtls_mpi_shift_r
#define blcrypto_suite_mpi_size mbedtls_mpi_size
#define blcrypto_suite_mpi_sub_int mbedtls_mpi_sub_int
#define blcrypto_suite_mpi_sub_mpi mbedtls_mpi_sub_mpi
#define blcrypto_suite_mpi_write_binary mbedtls_mpi_write_binary

#define crypto_ec_point_add bl808_sdk_crypto_ec_point_add
#include "../../build/bl_iot_sdk_b773b3f/components/security/blcrypto_suite/src/blcrypto_suite_supplicant_api.c"
#undef crypto_ec_point_add

int bl808_ecp_add_sae(const mbedtls_ecp_group *, mbedtls_ecp_point *,
                      const mbedtls_ecp_point *, const mbedtls_ecp_point *);

int crypto_ec_point_add(struct crypto_ec *e, const struct crypto_ec_point *a,
                        const struct crypto_ec_point *b, struct crypto_ec_point *c)
{
    if (e == NULL || a == NULL || b == NULL || c == NULL) {
        return -1;
    }

    /* The inputs are affine, and the supplicant can write back to either. */
    return bl808_ecp_add_sae(&e->group, (mbedtls_ecp_point *)c,
                            (const mbedtls_ecp_point *)a,
                            (const mbedtls_ecp_point *)b) == 0 ? 0 : -1;
}

/* Group 19 SAE H2E, using the Simplified SWU map with Z = -10. */
#include <mbedtls/platform_util.h>
#include "utils/common.h"
#include "crypto/sha256.h"

static int p256_mul(mbedtls_mpi *out, const mbedtls_mpi *left,
                    const mbedtls_mpi *right, const mbedtls_mpi *prime)
{
    int ret = mbedtls_mpi_mul_mpi(out, left, right);
    return ret ? ret : mbedtls_mpi_mod_mpi(out, out, prime);
}

static int p256_curve_y2(mbedtls_mpi *out, const mbedtls_mpi *x,
                         const mbedtls_ecp_group *group)
{
    int ret;
    /* x^3 - 3x + B */
    MBEDTLS_MPI_CHK(p256_mul(out, x, x, &group->P));
    MBEDTLS_MPI_CHK(mbedtls_mpi_sub_int(out, out, 3));
    MBEDTLS_MPI_CHK(p256_mul(out, out, x, &group->P));
    MBEDTLS_MPI_CHK(mbedtls_mpi_add_mpi(out, out, &group->B));
    ret = mbedtls_mpi_mod_mpi(out, out, &group->P);
cleanup:
    return ret;
}

static int p256_sswu(mbedtls_ecp_group *group, mbedtls_ecp_point *point,
                    const u8 input[48])
{
    const mbedtls_mpi *p = &group->P;
    /* For P-256, -B/A = B/3 and B/(Z*A) = B/30. */
    static const u8 b_div_3[32] = {
        0x73, 0x97, 0x67, 0x47, 0xe3, 0x68, 0xdb, 0xf8,
        0x3b, 0xf9, 0x3f, 0x1c, 0x7c, 0xdd, 0x82, 0x3e,
        0xcc, 0x5f, 0x02, 0x3b, 0x44, 0x1b, 0xe5, 0xa7,
        0x69, 0x44, 0xbe, 0xbf, 0x62, 0x9b, 0x75, 0x6e,
    };
    static const u8 b_div_30[32] = {
        0xa5, 0x28, 0xbd, 0x86, 0x96, 0xbd, 0xaf, 0x99,
        0x6c, 0x65, 0xb9, 0x82, 0xd9, 0x49, 0x59, 0xd3,
        0x14, 0x6f, 0xe6, 0xa0, 0x20, 0x69, 0x30, 0x90,
        0xbd, 0xba, 0x13, 0x13, 0x23, 0x75, 0xf2, 0x24,
    };
    mbedtls_mpi u, zu2, m, t, exponent, x2, y1, y2, root2, check, rr;
    mbedtls_mpi *const temps[] = {
        &u, &zu2, &m, &t, &exponent, &x2, &y1, &y2, &root2, &check, &rr
    };
    for (size_t i = 0; i < sizeof(temps) / sizeof(temps[0]); i++)
        mbedtls_mpi_init(temps[i]);

    int ret;
    MBEDTLS_MPI_CHK(mbedtls_mpi_read_binary(&u, input, 48));
    MBEDTLS_MPI_CHK(mbedtls_mpi_mod_mpi(&u, &u, p));
    MBEDTLS_MPI_CHK(p256_mul(&zu2, &u, &u, p));
    MBEDTLS_MPI_CHK(mbedtls_mpi_mul_int(&zu2, &zu2, 10));
    MBEDTLS_MPI_CHK(mbedtls_mpi_sub_mpi(&zu2, p, &zu2));
    MBEDTLS_MPI_CHK(p256_mul(&m, &zu2, &zu2, p));
    MBEDTLS_MPI_CHK(mbedtls_mpi_add_mpi(&m, &m, &zu2));
    MBEDTLS_MPI_CHK(mbedtls_mpi_mod_mpi(&m, &m, p));
    MBEDTLS_MPI_CHK(mbedtls_mpi_sub_int(&exponent, p, 2));
    MBEDTLS_MPI_CHK(mbedtls_mpi_exp_mod(&t, &m, &exponent, p, &rr));
    MBEDTLS_MPI_CHK(mbedtls_mpi_add_int(&t, &t, 1));
    MBEDTLS_MPI_CHK(mbedtls_mpi_read_binary(&point->MBEDTLS_PRIVATE(X), b_div_3, 32));
    MBEDTLS_MPI_CHK(p256_mul(&point->MBEDTLS_PRIVATE(X), &point->MBEDTLS_PRIVATE(X), &t, p));
    MBEDTLS_MPI_CHK(mbedtls_mpi_read_binary(&check, b_div_30, 32));
    MBEDTLS_MPI_CHK(mbedtls_mpi_safe_cond_assign(&point->MBEDTLS_PRIVATE(X), &check,
                                              mbedtls_mpi_cmp_int(&m, 0) == 0));
    MBEDTLS_MPI_CHK(p256_mul(&x2, &point->MBEDTLS_PRIVATE(X), &zu2, p));
    MBEDTLS_MPI_CHK(p256_curve_y2(&y1, &point->MBEDTLS_PRIVATE(X), group));
    MBEDTLS_MPI_CHK(p256_curve_y2(&y2, &x2, group));
    MBEDTLS_MPI_CHK(mbedtls_mpi_add_int(&exponent, p, 1));
    MBEDTLS_MPI_CHK(mbedtls_mpi_shift_r(&exponent, 2));
    MBEDTLS_MPI_CHK(mbedtls_mpi_exp_mod(&point->MBEDTLS_PRIVATE(Y), &y1, &exponent, p, &rr));
    MBEDTLS_MPI_CHK(mbedtls_mpi_exp_mod(&root2, &y2, &exponent, p, &rr));
    MBEDTLS_MPI_CHK(p256_mul(&check, &point->MBEDTLS_PRIVATE(Y), &point->MBEDTLS_PRIVATE(Y), p));
    unsigned char use_x2 = mbedtls_mpi_cmp_mpi(&check, &y1) != 0;
    MBEDTLS_MPI_CHK(mbedtls_mpi_safe_cond_assign(&point->MBEDTLS_PRIVATE(X), &x2, use_x2));
    MBEDTLS_MPI_CHK(mbedtls_mpi_safe_cond_assign(&point->MBEDTLS_PRIVATE(Y), &root2, use_x2));
    MBEDTLS_MPI_CHK(mbedtls_mpi_sub_mpi(&check, p, &point->MBEDTLS_PRIVATE(Y)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_safe_cond_assign(&point->MBEDTLS_PRIVATE(Y), &check,
        mbedtls_mpi_get_bit(&u, 0) ^ mbedtls_mpi_get_bit(&point->MBEDTLS_PRIVATE(Y), 0)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_lset(&point->MBEDTLS_PRIVATE(Z), 1));
    ret = mbedtls_ecp_check_pubkey(group, point);

cleanup:
    for (size_t i = 0; i < sizeof(temps) / sizeof(temps[0]); i++)
        mbedtls_mpi_free(temps[i]);
    return ret;
}

static int p256_sae_map(mbedtls_ecp_group *group, mbedtls_ecp_point *point,
                       const u8 seed[32], const char *label)
{
    u8 round = 1, block[32], uniform[48];
    const u8 *data[] = { block, (const u8 *)label, &round };
    const size_t lengths[] = { sizeof(block), os_strlen(label), 1 };
    int ret = -1;
    if (hmac_sha256_vector(seed, 32, 2, data + 1, lengths + 1, block) == 0) {
        os_memcpy(uniform, block, 32);
        round++;
        if (hmac_sha256_vector(seed, 32, 3, data, lengths, block) == 0) {
            os_memcpy(uniform + 32, block, 16);
            ret = p256_sswu(group, point, uniform);
        }
    }
    mbedtls_platform_zeroize(block, sizeof(block));
    mbedtls_platform_zeroize(uniform, sizeof(uniform));
    return ret;
}

struct crypto_ec_point *bl808_sae_p256_h2e(
    struct crypto_ec *ec, const u8 *ssid, size_t ssid_len,
    const u8 *password, size_t password_len, const u8 *local, const u8 *peer)
{
    u8 seed[32], zero[32] = { 0 }, hash[32];
    bool local_higher = os_memcmp(local, peer, 6) > 0;
    const u8 *addrs[] = { local_higher ? local : peer, local_higher ? peer : local };
    const size_t lengths[] = { 6, 6 };
    mbedtls_ecp_point p1, p2, pt;
    mbedtls_mpi scalar, modulus;
    struct crypto_ec_point *pwe = NULL;
    mbedtls_ecp_point_init(&p1);
    mbedtls_ecp_point_init(&p2);
    mbedtls_ecp_point_init(&pt);
    mbedtls_mpi_init(&scalar);
    mbedtls_mpi_init(&modulus);

    if (hmac_sha256(ssid, ssid_len, password, password_len, seed) == 0 &&
        p256_sae_map(&ec->group, &p1, seed, "SAE Hash to Element u1 P1") == 0 &&
        p256_sae_map(&ec->group, &p2, seed, "SAE Hash to Element u2 P2") == 0 &&
        bl808_ecp_add_sae(&ec->group, &pt, &p1, &p2) == 0 &&
        hmac_sha256_vector(zero, sizeof(zero), 2, addrs, lengths, hash) == 0 &&
        mbedtls_mpi_read_binary(&scalar, hash, sizeof(hash)) == 0 &&
        mbedtls_mpi_sub_int(&modulus, &ec->group.N, 1) == 0 &&
        mbedtls_mpi_mod_mpi(&scalar, &scalar, &modulus) == 0 &&
        mbedtls_mpi_add_int(&scalar, &scalar, 1) == 0) {
        pwe = crypto_ec_point_init(ec);
        if (pwe && sae_ecp_mul(&ec->group, (mbedtls_ecp_point *)pwe, &scalar,
                               &pt, sae_random, NULL) != 0) {
            crypto_ec_point_deinit(pwe, 1);
            pwe = NULL;
        }
    }
    mbedtls_platform_zeroize(seed, sizeof(seed));
    mbedtls_platform_zeroize(hash, sizeof(hash));
    mbedtls_mpi_free(&modulus);
    mbedtls_mpi_free(&scalar);
    mbedtls_ecp_point_free(&pt);
    mbedtls_ecp_point_free(&p2);
    mbedtls_ecp_point_free(&p1);
    return pwe;
}
