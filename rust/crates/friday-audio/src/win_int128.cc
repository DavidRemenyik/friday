#include "absl/numeric/int128.h"

#if !defined(ABSL_HAVE_INTRINSIC_INT128)
namespace absl {
ABSL_NAMESPACE_BEGIN

namespace {
void DivMod(uint128 dividend, uint128 divisor, uint128* quotient, uint128* remainder) {
  uint128 q = 0;
  uint128 r = 0;
  for (int bit = 127; bit >= 0; --bit) {
    r = (r << 1) | ((dividend >> bit) & uint128(1));
    if (r >= divisor) {
      r -= divisor;
      q |= (uint128(1) << bit);
    }
  }
  *quotient = q;
  *remainder = r;
}

uint128 UnsignedAbs(int128 v) {
  return v < 0 ? -static_cast<uint128>(v) : static_cast<uint128>(v);
}
}

uint128 operator/(uint128 lhs, uint128 rhs) {
  uint128 q = 0;
  uint128 r = 0;
  DivMod(lhs, rhs, &q, &r);
  return q;
}

uint128 operator%(uint128 lhs, uint128 rhs) {
  uint128 q = 0;
  uint128 r = 0;
  DivMod(lhs, rhs, &q, &r);
  return r;
}

int128 operator/(int128 lhs, int128 rhs) {
  uint128 q = 0;
  uint128 r = 0;
  DivMod(UnsignedAbs(lhs), UnsignedAbs(rhs), &q, &r);
  return (lhs < 0) != (rhs < 0) ? -static_cast<int128>(q) : static_cast<int128>(q);
}

int128 operator%(int128 lhs, int128 rhs) {
  uint128 q = 0;
  uint128 r = 0;
  DivMod(UnsignedAbs(lhs), UnsignedAbs(rhs), &q, &r);
  return lhs < 0 ? -static_cast<int128>(r) : static_cast<int128>(r);
}

ABSL_NAMESPACE_END
}
#endif
