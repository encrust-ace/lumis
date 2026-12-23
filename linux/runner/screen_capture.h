#ifndef RUNNER_SCREEN_CAPTURE_H_
#define RUNNER_SCREEN_CAPTURE_H_

#include <flutter_linux/flutter_linux.h>

// Registers the native Wayland ScreenCast Portal + PipeWire/GStreamer capture
// channels (`uk.encrustace.lumis/screen_sync` and `.../screen_sync_frames`).
void screen_capture_register(FlView* view);

// Cleanly stops any active screen capture session and releases resources.
void screen_capture_shutdown();

#endif  // RUNNER_SCREEN_CAPTURE_H_
