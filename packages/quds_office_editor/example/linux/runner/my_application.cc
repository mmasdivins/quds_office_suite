#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <gio/gio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <cstdint>
#include <cstring>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static void font_catalog_call(FlMethodChannel*, FlMethodCall* call,
                              gpointer user_data) {
  if (g_strcmp0(fl_method_call_get_name(call), "availableFamilies") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  auto* view = GTK_WIDGET(user_data);
  PangoContext* context = gtk_widget_get_pango_context(view);
  PangoFontFamily** families = nullptr;
  int count = 0;
  pango_context_list_families(context, &families, &count);
  g_autoptr(FlValue) names = fl_value_new_list();
  for (int i = 0; i < count; ++i) {
    fl_value_append_take(
        names, fl_value_new_string(pango_font_family_get_name(families[i])));
  }
  g_free(families);
  fl_method_call_respond_success(call, names, nullptr);
}

static bool linux_desktop_matches(const char* needle) {
  const char* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktop == nullptr || needle == nullptr) return false;
  g_autofree gchar* lower_desktop = g_ascii_strdown(desktop, -1);
  g_autofree gchar* lower_needle = g_ascii_strdown(needle, -1);
  return std::strstr(lower_desktop, lower_needle) != nullptr;
}

static GSettingsSchema* lookup_gsettings_schema(const char* schema_id) {
  GSettingsSchemaSource* source = g_settings_schema_source_get_default();
  if (source == nullptr || schema_id == nullptr) return nullptr;
  return g_settings_schema_source_lookup(source, schema_id, TRUE);
}

static bool read_gsettings_uint_or_int(GSettings* settings,
                                       GSettingsSchema* schema,
                                       const char* key,
                                       int64_t* out_value) {
  if (!g_settings_schema_has_key(schema, key)) return false;
  g_autoptr(GVariant) value = g_settings_get_value(settings, key);
  if (value == nullptr) return false;
  if (g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) {
    *out_value = static_cast<int64_t>(g_variant_get_uint32(value));
    return true;
  }
  if (g_variant_is_of_type(value, G_VARIANT_TYPE_INT32)) {
    *out_value = static_cast<int64_t>(g_variant_get_int32(value));
    return true;
  }
  return false;
}

static bool check_gsettings_lock(const char* session_schema_id,
                                 const char* screensaver_schema_id,
                                 const char* lockdown_schema_id,
                                 int64_t idle_unit_seconds,
                                 int64_t delay_unit_seconds,
                                 int max_seconds) {
  g_autoptr(GSettingsSchema) session_schema =
      lookup_gsettings_schema(session_schema_id);
  g_autoptr(GSettingsSchema) screensaver_schema =
      lookup_gsettings_schema(screensaver_schema_id);
  if (session_schema == nullptr || screensaver_schema == nullptr) return false;

  if (lockdown_schema_id != nullptr) {
    g_autoptr(GSettingsSchema) lockdown_schema =
        lookup_gsettings_schema(lockdown_schema_id);
    if (lockdown_schema != nullptr &&
        g_settings_schema_has_key(lockdown_schema, "disable-lock-screen")) {
      g_autoptr(GSettings) lockdown = g_settings_new(lockdown_schema_id);
      if (g_settings_get_boolean(lockdown, "disable-lock-screen")) {
        return false;
      }
    }
  }

  g_autoptr(GSettings) session = g_settings_new(session_schema_id);
  g_autoptr(GSettings) screensaver = g_settings_new(screensaver_schema_id);

  if (!g_settings_schema_has_key(screensaver_schema, "lock-enabled") ||
      !g_settings_get_boolean(screensaver, "lock-enabled")) {
    return false;
  }

  int64_t idle_raw = 0;
  if (!read_gsettings_uint_or_int(session, session_schema, "idle-delay",
                                  &idle_raw) ||
      idle_raw <= 0) {
    return false;
  }

  int64_t lock_delay_raw = 0;
  if (read_gsettings_uint_or_int(screensaver, screensaver_schema, "lock-delay",
                                 &lock_delay_raw) &&
      lock_delay_raw < 0) {
    lock_delay_raw = 0;
  }

  const int64_t total_seconds =
      idle_raw * idle_unit_seconds + lock_delay_raw * delay_unit_seconds;
  return total_seconds > 0 && total_seconds <= static_cast<int64_t>(max_seconds);
}

static bool write_gsettings_uint_or_int(GSettings* settings,
                                        GSettingsSchema* schema,
                                        const char* key,
                                        int64_t new_value) {
  if (!g_settings_schema_has_key(schema, key) ||
      !g_settings_is_writable(settings, key)) {
    return false;
  }
  g_autoptr(GVariant) existing = g_settings_get_value(settings, key);
  if (existing == nullptr) return false;
  if (g_variant_is_of_type(existing, G_VARIANT_TYPE_UINT32)) {
    return g_settings_set_uint(settings, key, static_cast<guint>(new_value));
  }
  if (g_variant_is_of_type(existing, G_VARIANT_TYPE_INT32)) {
    return g_settings_set_int(settings, key, static_cast<gint>(new_value));
  }
  return false;
}

static bool apply_gsettings_lock(const char* session_schema_id,
                                 const char* screensaver_schema_id,
                                 const char* lockdown_schema_id,
                                 int max_seconds) {
  g_autoptr(GSettingsSchema) session_schema =
      lookup_gsettings_schema(session_schema_id);
  g_autoptr(GSettingsSchema) screensaver_schema =
      lookup_gsettings_schema(screensaver_schema_id);
  if (session_schema == nullptr || screensaver_schema == nullptr) return false;
  if (lockdown_schema_id != nullptr) {
    g_autoptr(GSettingsSchema) lockdown_schema =
        lookup_gsettings_schema(lockdown_schema_id);
    if (lockdown_schema != nullptr &&
        g_settings_schema_has_key(lockdown_schema, "disable-lock-screen")) {
      g_autoptr(GSettings) lockdown = g_settings_new(lockdown_schema_id);
      if (g_settings_get_boolean(lockdown, "disable-lock-screen")) {
        return false;
      }
    }
  }
  if (!g_settings_schema_has_key(session_schema, "idle-delay") ||
      !g_settings_schema_has_key(screensaver_schema, "lock-enabled")) {
    return false;
  }
  g_autoptr(GSettings) session = g_settings_new(session_schema_id);
  g_autoptr(GSettings) screensaver = g_settings_new(screensaver_schema_id);
  if (!g_settings_is_writable(session, "idle-delay") ||
      !g_settings_is_writable(screensaver, "lock-enabled")) {
    return false;
  }

  int64_t current_idle = 0;
  read_gsettings_uint_or_int(session, session_schema, "idle-delay",
                             &current_idle);
  const int64_t target_idle =
      (current_idle > 0 && current_idle <= max_seconds)
          ? current_idle
          : static_cast<int64_t>(max_seconds);

  if (!write_gsettings_uint_or_int(session, session_schema, "idle-delay",
                                   target_idle) ||
      !g_settings_set_boolean(screensaver, "lock-enabled", TRUE)) {
    return false;
  }
  write_gsettings_uint_or_int(screensaver, screensaver_schema, "lock-delay", 0);
  g_settings_sync();
  return check_gsettings_lock(session_schema_id, screensaver_schema_id,
                              lockdown_schema_id, 1, 1, max_seconds);
}

static bool check_kde_lock(int max_seconds) {
  g_autofree gchar* path =
      g_build_filename(g_get_user_config_dir(), "kscreenlockerrc", nullptr);
  g_autoptr(GKeyFile) keyfile = g_key_file_new();
  if (!g_key_file_load_from_file(keyfile, path, G_KEY_FILE_NONE, nullptr)) {
    return false;
  }
  g_autoptr(GError) error = nullptr;
  gboolean autolock = TRUE;
  if (g_key_file_has_key(keyfile, "Daemon", "Autolock", nullptr)) {
    autolock = g_key_file_get_boolean(keyfile, "Daemon", "Autolock", &error);
    if (error != nullptr) return false;
  }
  if (!autolock) return false;

  int timeout_minutes = 5;
  if (g_key_file_has_key(keyfile, "Daemon", "Timeout", nullptr)) {
    timeout_minutes =
        g_key_file_get_integer(keyfile, "Daemon", "Timeout", &error);
    if (error != nullptr) return false;
  }
  if (timeout_minutes <= 0) return false;

  int lock_grace_seconds = 5;
  if (g_key_file_has_key(keyfile, "Daemon", "LockGrace", nullptr)) {
    lock_grace_seconds =
        g_key_file_get_integer(keyfile, "Daemon", "LockGrace", &error);
    if (error != nullptr) {
      g_clear_error(&error);
      lock_grace_seconds = 5;
    }
    if (lock_grace_seconds < 0) lock_grace_seconds = 0;
  }

  const int64_t total_seconds =
      static_cast<int64_t>(timeout_minutes) * 60 + lock_grace_seconds;
  return total_seconds > 0 && total_seconds <= static_cast<int64_t>(max_seconds);
}

static bool linux_inactivity_lock_compliant(int max_seconds) {
  if (linux_desktop_matches("kde")) {
    return check_kde_lock(max_seconds);
  }
  if (linux_desktop_matches("cinnamon")) {
    return check_gsettings_lock("org.cinnamon.desktop.session",
                                "org.cinnamon.desktop.screensaver",
                                "org.cinnamon.desktop.lockdown", 1, 1,
                                max_seconds);
  }
  if (linux_desktop_matches("mate")) {
    return check_gsettings_lock("org.mate.session", "org.mate.screensaver",
                                "org.mate.lockdown", 60, 60, max_seconds);
  }
  if (linux_desktop_matches("gnome") || linux_desktop_matches("ubuntu") ||
      linux_desktop_matches("unity") || linux_desktop_matches("pantheon")) {
    return check_gsettings_lock("org.gnome.desktop.session",
                                "org.gnome.desktop.screensaver",
                                "org.gnome.desktop.lockdown", 1, 1,
                                max_seconds);
  }
  if (check_gsettings_lock("org.gnome.desktop.session",
                           "org.gnome.desktop.screensaver",
                           "org.gnome.desktop.lockdown", 1, 1, max_seconds)) {
    return true;
  }
  return check_kde_lock(max_seconds);
}

static bool linux_apply_inactivity_lock(int max_seconds) {
  if (linux_inactivity_lock_compliant(max_seconds)) return true;

  if (linux_desktop_matches("cinnamon")) {
    if (apply_gsettings_lock("org.cinnamon.desktop.session",
                             "org.cinnamon.desktop.screensaver",
                             "org.cinnamon.desktop.lockdown", max_seconds)) {
      return true;
    }
    g_spawn_command_line_async("cinnamon-settings screensaver", nullptr);
    return false;
  }
  if (linux_desktop_matches("kde")) {
    if (!g_spawn_command_line_async("systemsettings kcm_screenlocker",
                                    nullptr)) {
      g_spawn_command_line_async("kcmshell6 kcm_screenlocker", nullptr);
    }
    return false;
  }
  if (linux_desktop_matches("mate")) {
    g_spawn_command_line_async("mate-screensaver-preferences", nullptr);
    return false;
  }
  if (apply_gsettings_lock("org.gnome.desktop.session",
                           "org.gnome.desktop.screensaver",
                           "org.gnome.desktop.lockdown", max_seconds)) {
    return true;
  }
  g_spawn_command_line_async("gnome-control-center screen", nullptr);
  return false;
}

static void exchange_policy_call(FlMethodChannel*, FlMethodCall* call,
                                 gpointer) {
  FlValue* args = fl_method_call_get_args(call);
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_INT) {
    fl_method_call_respond_error(call, "invalid_timeout", nullptr, nullptr,
                                 nullptr);
    return;
  }
  const int64_t raw_seconds = fl_value_get_int(args);
  if (raw_seconds <= 0 || raw_seconds >= 9999) {
    fl_method_call_respond_error(call, "invalid_timeout", nullptr, nullptr,
                                 nullptr);
    return;
  }
  const int seconds = static_cast<int>(raw_seconds);
  const gchar* method = fl_method_call_get_name(call);
  if (g_strcmp0(method, "checkInactivityLock") == 0) {
    g_autoptr(FlValue) response =
        fl_value_new_bool(linux_inactivity_lock_compliant(seconds));
    fl_method_call_respond_success(call, response, nullptr);
    return;
  }
  if (g_strcmp0(method, "applyInactivityLock") == 0) {
    g_autoptr(FlValue) response =
        fl_value_new_bool(linux_apply_inactivity_lock(seconds));
    fl_method_call_respond_success(call, response, nullptr);
    return;
  }
  fl_method_call_respond_not_implemented(call, nullptr);
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  // Office-style chrome is drawn in Flutter. Hide GTK CSD / WM caption so
  // the window frame matches Microsoft Office (custom title + caption buttons).
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_title(window, "CrispOffice");
  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#2B579A");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* catalog = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "crispoffice/font-catalog", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(catalog, font_catalog_call, view,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(view), "font-catalog", catalog,
                         g_object_unref);
  FlMethodChannel* exchange_policy = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "crispoffice/exchange-policy", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(exchange_policy,
                                            exchange_policy_call, nullptr,
                                            nullptr);
  g_object_set_data_full(G_OBJECT(view), "exchange-policy", exchange_policy,
                         g_object_unref);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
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
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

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

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
