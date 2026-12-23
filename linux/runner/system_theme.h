#ifndef RUNNER_SYSTEM_THEME_H_
#define RUNNER_SYSTEM_THEME_H_

#include <flutter_linux/flutter_linux.h>

// Registers XDG Desktop Portal Settings theme/accent channels
// (`uk.encrustace.lumis/theme` and `.../theme_changes`).
void system_theme_register(FlView* view);

// Cleanly unsubscribes and releases resources.
void system_theme_shutdown();

#endif  // RUNNER_SYSTEM_THEME_H_
