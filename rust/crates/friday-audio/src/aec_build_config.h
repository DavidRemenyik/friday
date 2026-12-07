#include <stdint.h>
#include "rtc_base/system/arch.h"

// The vendored source list omits the x86 AVX2 objects; select its scalar paths instead.
#undef WEBRTC_ARCH_X86_FAMILY
