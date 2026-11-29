/* Adapt the pinned SDK supplicant API to the shared Mbed TLS math. */
#include <mbedtls/bignum.h>
#include <mbedtls/ecp.h>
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
