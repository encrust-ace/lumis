#ifndef RUNNER_REMOTE_INPUT_H_
#define RUNNER_REMOTE_INPUT_H_

#include <flutter_linux/flutter_linux.h>

// Registers the native Wayland/XDG RemoteDesktop portal input channel
// (`uk.encrustace.lumis/remote_input`) for remote cursor & keyboard control.
void remote_input_register(FlView* view);
void remote_input_shutdown();

#endif  // RUNNER_REMOTE_INPUT_H_
