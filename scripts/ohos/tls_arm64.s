#include "textflag.h"

// The OHOS loader requires dynamic TLS for shared objects loaded by ArkTS.
TEXT runtime·load_g(SB),NOSPLIT|NOFRAME,$0
    JMP verge_load_g(SB)

TEXT runtime·save_g(SB),NOSPLIT|NOFRAME,$0
    JMP verge_save_g(SB)
