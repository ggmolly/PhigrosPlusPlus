// runs a call of native.zig, false with why when it threw: a lua error then, instead of the end of the app or of a jump
// over lua's own frames and its lock (il2cpp's exceptions are c++'s)
#import <Foundation/Foundation.h>

void phigrospp_call(void *image, uintptr_t code, const void *stack, size_t size); // thunks.S

bool guarded(void *image, uintptr_t code, const void *stack, size_t size, char *why, size_t room) {
  @try {
    phigrospp_call(image, code, stack, size);
    return true;
  } @catch (id thrown) {
    strlcpy(why, [thrown description].UTF8String ?: "an exception", room);
  } @catch (...) {
    strlcpy(why, "a c++ exception", room);
  }
  return false;
}
