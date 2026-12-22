#import "PlayerStart.h"

BOOL PanchamStartPlayer(AVAudioPlayerNode *player) {
    @try {
        [player play];
        return YES;
    } @catch (NSException *exception) {
        NSLog(@"Pancham: the player didn't start: %@", exception.reason);
        return NO;
    }
}
