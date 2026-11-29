/* RSA public-key exponentiation on the BL808 PKA, behind the stock Mbed TLS
 * bignum module. This file is compiled instead of library/bignum.c when
 * BL808_MBEDTLS_HW_RSA is set: it includes that file with
 * mbedtls_mpi_exp_mod_unsafe renamed (it stays available as the software
 * path) and provides the public one, which tries the PKA first.
 *
 * mbedtls_mpi_exp_mod_unsafe is what Mbed TLS calls when base, exponent and
 * modulus are all public: the RSA public operation (rsa.c), i.e. signature
 * checks. mbedtls_mpi_exp_mod, used with private exponents, is not touched.
 *
 * All policy (sizes, probe, ownership, counters) and the PKA program are in
 * rsa_alt.nim / rsa_engine.nim; this file only converts between Mbed TLS
 * numbers and big-endian strings of the PKA register's length. */
#define mbedtls_mpi_exp_mod_unsafe bl808_software_mpi_exp_mod_unsafe
#include "../../../vendor/mbedtls/library/bignum.c"
#undef mbedtls_mpi_exp_mod_unsafe

#if defined(MBEDTLS_BIGNUM_C)

/* 0: success. 1: unsupported input. Negative: hardware error. */
extern int bl808_mbedtls_rsa_exp_mod(const unsigned char *n, const unsigned char *a,
                                     uint32_t e, unsigned char *x, size_t length);

/* The smallest PKA register the program uses that holds a modulus of this
 * many bytes; 0 if there is none (below 264 or above 2048 bits). */
static size_t bl808_rsa_register_bytes(size_t bytes)
{
    static const unsigned short sizes[] = { 64, 96, 128, 192, 256 };
    for (size_t i = 0; bytes > 32 && i < sizeof(sizes) / sizeof(sizes[0]); i++) {
        if (bytes <= sizes[i]) {
            return sizes[i];
        }
    }
    return 0;
}

/* 0 on success, 1 for inputs handled by software, negative on failure. */
static int bl808_rsa_try_hardware(mbedtls_mpi *X, const mbedtls_mpi *A,
                                  const mbedtls_mpi *E, const mbedtls_mpi *N)
{
    int ret = MBEDTLS_ERR_ERROR_CORRUPTION_DETECTED;
    size_t length;
    uint32_t e;
    unsigned char *buffer;

    if (mbedtls_mpi_cmp_int(N, 0) <= 0 || (N->p[0] & 1) == 0 ||
        mbedtls_mpi_cmp_int(A, 0) < 0 || mbedtls_mpi_cmp_mpi(A, N) >= 0 ||
        mbedtls_mpi_cmp_int(E, 3) < 0 || mbedtls_mpi_bitlen(E) > 23) {
        return 1;
    }
    length = bl808_rsa_register_bytes(mbedtls_mpi_size(N));
    if (length == 0) {
        return 1;
    }
    e = (uint32_t) E->p[0];
    buffer = mbedtls_calloc(2, length);
    if (buffer == NULL) {
        return MBEDTLS_ERR_MPI_ALLOC_FAILED;
    }

    MBEDTLS_MPI_CHK(mbedtls_mpi_write_binary(N, buffer, length));
    MBEDTLS_MPI_CHK(mbedtls_mpi_write_binary(A, buffer + length, length));
    /* The provider consumes the base before writing the residue. */
    MBEDTLS_MPI_CHK(bl808_mbedtls_rsa_exp_mod(buffer, buffer + length, e,
                                            buffer + length, length));
    ret = mbedtls_mpi_read_binary(X, buffer + length, length);

cleanup:
    mbedtls_free(buffer);
    return ret;
}

int mbedtls_mpi_exp_mod_unsafe(mbedtls_mpi *X, const mbedtls_mpi *A,
                               const mbedtls_mpi *E, const mbedtls_mpi *N,
                               mbedtls_mpi *prec_RR)
{
    int ret = bl808_rsa_try_hardware(X, A, E, N);
    if (ret <= 0) {
        return ret;
    }
    return bl808_software_mpi_exp_mod_unsafe(X, A, E, N, prec_RR);
}

#endif /* MBEDTLS_BIGNUM_C */
