#import "AudioTap.h"

BOOL DDInstallInputTap(AVAudioInputNode *node, AVAudioFormat *format, AVAudioNodeTapBlock block) {
    // CoreAudio can lose the route between checking the hardware and installing
    // the tap. AVFAudio can raise NSException, which Swift do/catch cannot catch.
    @try {
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270000
        if (@available(macOS 27.0, *)) {
            NSError *error = nil;
            return [node installTapOnBus:0 bufferSize:1024 format:format error:&error block:block];
        }
#endif
        [node installTapOnBus:0 bufferSize:1024 format:format block:block];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
