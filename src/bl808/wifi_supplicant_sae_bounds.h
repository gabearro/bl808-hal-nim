#include "common/sae.h"

/* Both SAE translation units use this limit for local scalars and for the
 * maximum commit buffer size. Finite-field builds retain the SDK's bound. */
#if defined(CONFIG_WPA3_SAE) && defined(SAE_FFC) && !SAE_FFC
#undef SAE_MAX_PRIME_LEN
#define SAE_MAX_PRIME_LEN SAE_MAX_ECC_PRIME_LEN
#endif
