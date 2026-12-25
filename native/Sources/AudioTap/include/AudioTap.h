#import <AVFAudio/AVFAudio.h>

/// Return NO if the device changes or its driver rejects the requested format.
BOOL DDInstallInputTap(AVAudioInputNode * _Nonnull node,
                       AVAudioFormat * _Nonnull format,
                       AVAudioNodeTapBlock _Nonnull block);
