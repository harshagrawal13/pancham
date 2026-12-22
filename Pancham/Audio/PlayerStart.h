#import <AVFAudio/AVFAudio.h>

/// Starts a player whose engine is running. Returns NO when the Mac runs no audio on the output (its lid is
/// closed, say): `-[AVAudioPlayerNode play]` then waits 5 s and raises an exception, which Swift can't catch.
BOOL PanchamStartPlayer(AVAudioPlayerNode * _Nonnull player);
