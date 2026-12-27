#ifndef RUNNER_AUDIO_CAPTURE_H_
#define RUNNER_AUDIO_CAPTURE_H_

#include <flutter_linux/flutter_linux.h>

// Registers native Linux microphone FFT capture on the same channels as Android:
// `uk.encrustace.lumis/audio` and `uk.encrustace.lumis/audio_stream`.
void audio_capture_register(FlView* view);
void audio_capture_shutdown();

#endif  // RUNNER_AUDIO_CAPTURE_H_
