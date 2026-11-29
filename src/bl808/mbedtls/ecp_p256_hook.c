/* P-256 scalar multiplication on the BL808 PKA, behind the stock Mbed TLS ECP
 * module. It includes library/ecp.c and exposes mixed addition for SAE.
 * With BL808_MBEDTLS_HW_P256, it renames the stock multiplication entry
 * points and provides public wrappers that try the PKA first for secp256r1.
 *
 * Covered: every multiplication requested from outside ecp.c. That is the
 * ECDH public key (psa_crypto_ecp.c) and shared secret (ecdh.c) of a TLS key
 * exchange, and the m*G + n*Q of ECDSA verification (ecdsa.c, through
 * mbedtls_ecp_muladd): the products the PKA takes, added in software.
 * Not covered: multiplications ecp.c makes for itself (key-pair checks).
 *
 * All policy (probe, ownership, counters) is in p256_alt.nim; this file only
 * converts between Mbed TLS numbers and 32-byte big-endian strings. */
#if defined(BL808_MBEDTLS_HW_P256)
#define mbedtls_ecp_mul bl808_software_ecp_mul
#define mbedtls_ecp_mul_restartable bl808_software_ecp_mul_restartable
#define mbedtls_ecp_muladd bl808_software_ecp_muladd
#define mbedtls_ecp_muladd_restartable bl808_software_ecp_muladd_restartable
#endif
#include "../../../vendor/mbedtls/library/ecp.c"
#if defined(BL808_MBEDTLS_HW_P256)
#undef mbedtls_ecp_mul
#undef mbedtls_ecp_mul_restartable
#undef mbedtls_ecp_muladd
#undef mbedtls_ecp_muladd_restartable

#if defined(MBEDTLS_ECP_C) && defined(MBEDTLS_ECP_DP_SECP256R1_ENABLED)

#define BL808_P256_BYTES 32

/* 0: success. 1: use the software base-point path. Negative: hardware error. */
extern int bl808_mbedtls_p256_mul(const unsigned char *scalar,
                                  const unsigned char *px, const unsigned char *py,
                                  unsigned char *rx, unsigned char *ry);
/* The product just returned is not a point on the curve. */
extern void bl808_mbedtls_p256_reject(void);

/* 0 on success. 1 delegates to software. Negative values report errors. */
static int bl808_p256_try_hardware(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                                   const mbedtls_mpi *m, const mbedtls_ecp_point *P)
{
    int ret = MBEDTLS_ERR_ERROR_CORRUPTION_DETECTED;
    unsigned char scalar[BL808_P256_BYTES], px[BL808_P256_BYTES], py[BL808_P256_BYTES];
    unsigned char rx[BL808_P256_BYTES], ry[BL808_P256_BYTES];
    mbedtls_ecp_point T;

    if (grp->id != MBEDTLS_ECP_DP_SECP256R1 || mbedtls_mpi_cmp_int(&P->Z, 1) != 0) {
        return 1;
    }
    /* The checks the software path makes before it multiplies. */
    if ((ret = mbedtls_ecp_check_privkey(grp, m)) != 0 ||
        (ret = mbedtls_ecp_check_pubkey(grp, P)) != 0) {
        return ret;
    }

    mbedtls_ecp_point_init(&T);
    MBEDTLS_MPI_CHK(mbedtls_mpi_write_binary(m, scalar, sizeof(scalar)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_write_binary(&P->X, px, sizeof(px)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_write_binary(&P->Y, py, sizeof(py)));
    MBEDTLS_MPI_CHK(bl808_mbedtls_p256_mul(scalar, px, py, rx, ry));
    MBEDTLS_MPI_CHK(mbedtls_mpi_read_binary(&T.X, rx, sizeof(rx)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_read_binary(&T.Y, ry, sizeof(ry)));
    MBEDTLS_MPI_CHK(mbedtls_mpi_lset(&T.Z, 1));
    /* A result that is not on the curve is a hardware fault, never an answer. */
    ret = mbedtls_ecp_check_pubkey(grp, &T);
    if (ret != 0) {
        if (ret == MBEDTLS_ERR_ECP_INVALID_KEY) {
            bl808_mbedtls_p256_reject();
            ret = MBEDTLS_ERR_PLATFORM_HW_ACCEL_FAILED;
        }
        goto cleanup;
    }
    MBEDTLS_MPI_CHK(mbedtls_ecp_copy(R, &T));

cleanup:
    mbedtls_platform_zeroize(scalar, sizeof(scalar));
    mbedtls_platform_zeroize(rx, sizeof(rx));
    mbedtls_platform_zeroize(ry, sizeof(ry));
    mbedtls_ecp_point_free(&T);
    return ret;
}

int mbedtls_ecp_mul_restartable(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                                const mbedtls_mpi *m, const mbedtls_ecp_point *P,
                                int (*f_rng)(void *, unsigned char *, size_t), void *p_rng,
                                mbedtls_ecp_restart_ctx *rs_ctx)
{
    if (f_rng == NULL) {
        return MBEDTLS_ERR_ECP_BAD_INPUT_DATA;
    }
    if (rs_ctx == NULL) {
        int ret = bl808_p256_try_hardware(grp, R, m, P);
        if (ret <= 0) {
            return ret;
        }
    }
    return bl808_software_ecp_mul_restartable(grp, R, m, P, f_rng, p_rng, rs_ctx);
}

int mbedtls_ecp_mul(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                    const mbedtls_mpi *m, const mbedtls_ecp_point *P,
                    int (*f_rng)(void *, unsigned char *, size_t), void *p_rng)
{
    return mbedtls_ecp_mul_restartable(grp, R, m, P, f_rng, p_rng, NULL);
}

/* Add the products with Mbed TLS's mixed-addition routine. Return 1
 * when both products belong to the stock implementation. */
static int bl808_p256_try_hardware_muladd(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                                          const mbedtls_mpi *m, const mbedtls_ecp_point *P,
                                          const mbedtls_mpi *n, const mbedtls_ecp_point *Q)
{
    int ret = MBEDTLS_ERR_ERROR_CORRUPTION_DETECTED;
    mbedtls_ecp_point mP, nQ;
    mbedtls_mpi tmp[4];

    if (grp->id != MBEDTLS_ECP_DP_SECP256R1) {
        return 1;
    }
    mbedtls_ecp_point_init(&mP);
    mbedtls_ecp_point_init(&nQ);
    mpi_init_many(tmp, sizeof(tmp) / sizeof(mbedtls_mpi));
    /* The provider declines multiples of the base point (the software table
     * for G is faster than the PKA): that product is then made here as the
     * stock function makes it, and the other one still comes from the PKA.
     * With neither on the PKA the stock function does all of it. */
    {
        int p_result = mbedtls_mpi_cmp_int(m, 0) > 0 ?
                       bl808_p256_try_hardware(grp, &mP, m, P) : 1;
        int q_result;
        if (p_result < 0) {
            ret = p_result;
            goto cleanup;
        }
        q_result = mbedtls_mpi_cmp_int(n, 0) > 0 ?
                   bl808_p256_try_hardware(grp, &nQ, n, Q) : 1;
        if (q_result < 0) {
            ret = q_result;
            goto cleanup;
        }
        if (p_result == 1 && q_result == 1) {
            ret = 1;
            goto cleanup;
        }
        if (p_result == 1) {
            MBEDTLS_MPI_CHK(mbedtls_ecp_mul_shortcuts(grp, &mP, m, P, NULL));
        }
        if (q_result == 1) {
            MBEDTLS_MPI_CHK(mbedtls_ecp_mul_shortcuts(grp, &nQ, n, Q, NULL));
        }
    }
    /* As the stock function: a mixed addition (it handles equal and opposite
     * points), then back to affine coordinates. */
    MBEDTLS_MPI_CHK(ecp_add_mixed(grp, &nQ, &mP, &nQ, tmp));
    MBEDTLS_MPI_CHK(ecp_normalize_jac(grp, &nQ));
    MBEDTLS_MPI_CHK(mbedtls_ecp_copy(R, &nQ));

cleanup:
    mpi_free_many(tmp, sizeof(tmp) / sizeof(mbedtls_mpi));
    mbedtls_ecp_point_free(&nQ);
    mbedtls_ecp_point_free(&mP);
    return ret;
}

int mbedtls_ecp_muladd_restartable(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                                   const mbedtls_mpi *m, const mbedtls_ecp_point *P,
                                   const mbedtls_mpi *n, const mbedtls_ecp_point *Q,
                                   mbedtls_ecp_restart_ctx *rs_ctx)
{
    if (rs_ctx == NULL) {
        int ret = bl808_p256_try_hardware_muladd(grp, R, m, P, n, Q);
        if (ret <= 0) {
            return ret;
        }
    }
    return bl808_software_ecp_muladd_restartable(grp, R, m, P, n, Q, rs_ctx);
}

int mbedtls_ecp_muladd(mbedtls_ecp_group *grp, mbedtls_ecp_point *R,
                       const mbedtls_mpi *m, const mbedtls_ecp_point *P,
                       const mbedtls_mpi *n, const mbedtls_ecp_point *Q)
{
    return mbedtls_ecp_muladd_restartable(grp, R, m, P, n, Q, NULL);
}

#endif /* MBEDTLS_ECP_C && MBEDTLS_ECP_DP_SECP256R1_ENABLED */
#endif /* BL808_MBEDTLS_HW_P256 */

#if defined(BL808_MBEDTLS_SAE) && defined(MBEDTLS_ECP_C) && defined(MBEDTLS_ECP_DP_SECP256R1_ENABLED)
int bl808_ecp_add_sae(const mbedtls_ecp_group *group, mbedtls_ecp_point *sum,
                     const mbedtls_ecp_point *left, const mbedtls_ecp_point *right)
{
    mbedtls_mpi tmp[4];
    mpi_init_many(tmp, 4);
    int ret = ecp_add_mixed(group, sum, left, right, tmp);
    if (ret == 0) {
        ret = ecp_normalize_jac(group, sum);
    }
    mpi_free_many(tmp, 4);
    return ret;
}
#endif
