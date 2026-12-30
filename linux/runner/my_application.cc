#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "audio_capture.h"
#include "flutter/generated_plugin_registrant.h"
#include "remote_input.h"
#include "screen_capture.h"
#include "system_theme.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  gboolean start_hidden;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  if (!self->start_hidden) {
    gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
  }
}

static void on_storage_method_call(FlMethodChannel* /*channel*/,
                                   FlMethodCall* method_call,
                                   gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "pickFolder") == 0) {
    GtkWindow* parent = GTK_WINDOW(user_data);
    GtkFileChooserNative* chooser = gtk_file_chooser_native_new(
        "Choose Shared Folder", parent, GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
        "Select", "Cancel");
    const gint res = gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser));
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* path =
          gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
      if (path != nullptr) {
        response = FL_METHOD_RESPONSE(
            fl_method_success_response_new(fl_value_new_string(path)));
      } else {
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
      }
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    g_object_unref(chooser);
  } else if (g_strcmp0(method, "pickFile") == 0) {
    GtkWindow* parent = GTK_WINDOW(user_data);
    GtkFileChooserNative* chooser = gtk_file_chooser_native_new(
        "Choose Backup JSON", parent, GTK_FILE_CHOOSER_ACTION_OPEN,
        "Open", "Cancel");
    GtkFileFilter* filter = gtk_file_filter_new();
    gtk_file_filter_set_name(filter, "JSON files (*.json)");
    gtk_file_filter_add_pattern(filter, "*.json");
    gtk_file_chooser_add_filter(GTK_FILE_CHOOSER(chooser), filter);
    const gint res = gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser));
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* path =
          gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
      if (path != nullptr) {
        g_autoptr(FlValue) map = fl_value_new_map();
        g_autofree gchar* base = g_path_get_basename(path);
        fl_value_set_string_take(map, "path", fl_value_new_string(path));
        fl_value_set_string_take(map, "name", fl_value_new_string(base));
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
      } else {
        response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
      }
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
    g_object_unref(chooser);
  } else if (g_strcmp0(method, "saveFile") == 0) {
    GtkWindow* parent = GTK_WINDOW(user_data);
    FlValue* args = fl_method_call_get_args(method_call);
    const gchar* file_name = "lumis-backup.json";
    const gchar* content = "";
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* fn = fl_value_lookup_string(args, "fileName");
      FlValue* ct = fl_value_lookup_string(args, "content");
      if (fn != nullptr && fl_value_get_type(fn) == FL_VALUE_TYPE_STRING) {
        file_name = fl_value_get_string(fn);
      }
      if (ct != nullptr && fl_value_get_type(ct) == FL_VALUE_TYPE_STRING) {
        content = fl_value_get_string(ct);
      }
    }
    GtkFileChooserNative* chooser = gtk_file_chooser_native_new(
        "Save Backup JSON", parent, GTK_FILE_CHOOSER_ACTION_SAVE,
        "Save", "Cancel");
    gtk_file_chooser_set_do_overwrite_confirmation(
        GTK_FILE_CHOOSER(chooser), TRUE);
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(chooser), file_name);
    const gint res = gtk_native_dialog_run(GTK_NATIVE_DIALOG(chooser));
    gboolean ok = FALSE;
    if (res == GTK_RESPONSE_ACCEPT) {
      g_autofree gchar* path =
          gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(chooser));
      if (path != nullptr) {
        ok = g_file_set_contents(path, content, -1, nullptr);
      }
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(ok)));
    g_object_unref(chooser);
  } else if (g_strcmp0(method, "showWindow") == 0) {
    GtkWindow* parent = GTK_WINDOW(user_data);
    if (parent != nullptr) {
      gtk_window_present(parent);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else if (g_strcmp0(method, "quitApp") == 0) {
    GApplication* app = g_application_get_default();
    if (app != nullptr) {
      g_application_quit(app);
    }
    response = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(TRUE)));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  // Single-instance: focus the existing window instead of opening a second one.
  GList* windows = gtk_application_get_windows(GTK_APPLICATION(application));
  if (windows != nullptr && windows->data != nullptr) {
    self->start_hidden = FALSE;
    gtk_window_present(GTK_WINDOW(windows->data));
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "Lumis");

  // Set window icon from bundled hicolor icon with themed fallback.
  gtk_window_set_default_icon_name("uk.encrustace.lumis");
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icon_path = g_build_filename(
        exe_dir, "data", "icons", "hicolor", "256x256", "apps",
        "uk.encrustace.lumis.png", nullptr);
    if (g_file_test(icon_path, G_FILE_TEST_EXISTS)) {
      gtk_window_set_icon_from_file(window, icon_path, nullptr);
    }
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  audio_capture_register(view);
  remote_input_register(view);
  screen_capture_register(view);
  system_theme_register(view);

  g_autoptr(FlStandardMethodCodec) storage_codec =
      fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  FlMethodChannel* storage_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "uk.encrustace.lumis/storage",
      FL_METHOD_CODEC(storage_codec));
  fl_method_channel_set_method_call_handler(
      storage_channel, on_storage_method_call, window, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);
  self->start_hidden = FALSE;
  for (gchar** arg = self->dart_entrypoint_arguments; arg != nullptr && *arg != nullptr; ++arg) {
    if (g_strcmp0(*arg, "--hidden") == 0) {
      self->start_hidden = TRUE;
      break;
    }
  }

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  // Keep running in the background when started with --hidden.
  if (self->start_hidden && !g_application_get_is_remote(application)) {
    g_application_hold(application);
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  audio_capture_shutdown();
  remote_input_shutdown();
  screen_capture_shutdown();
  system_theme_shutdown();
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("Lumis");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
