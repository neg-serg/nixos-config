/*
 * gcr-prompter-egui.c: GcrSystemPrompter backend that renders keyring prompts
 * with pinentry-egui instead of the GTK GcrPromptDialog.
 *
 * gnome-keyring talks to org.gnome.keyring.{System,Private}Prompter over
 * D-Bus; libgcr implements that protocol and the secret exchange. This file
 * only implements the GcrPrompt interface by driving pinentry-egui over its
 * Assuan stdin/stdout protocol (one short-lived pinentry process per prompt).
 */
#define GCR_API_SUBJECT_TO_CHANGE
#include <gcr/gcr-base.h>
#include <gio/gio.h>
#include <glib.h>

#include <string.h>

#ifndef PINENTRY_EGUI_PATH
#error "PINENTRY_EGUI_PATH is not defined"
#endif

#define PROMPTER_SYSTEM_NAME "org.gnome.keyring.SystemPrompter"
#define PROMPTER_PRIVATE_NAME "org.gnome.keyring.PrivatePrompter"
#define PROMPTER_TIMEOUT_SECONDS 10

/* pinentry-egui understands these SET commands; every prompt sends all of
 * them so the response parser can count a fixed prefix. */
#define PROMPT_SET_COMMANDS 6

typedef enum {
  PROP_0,
  PROP_TITLE,
  PROP_MESSAGE,
  PROP_DESCRIPTION,
  PROP_WARNING,
  PROP_PASSWORD_NEW,
  PROP_PASSWORD_STRENGTH,
  PROP_CHOICE_LABEL,
  PROP_CHOICE_CHOSEN,
  PROP_CALLER_WINDOW,
  PROP_CONTINUE_LABEL,
  PROP_CANCEL_LABEL,
} EguiPromptProperty;

G_DECLARE_FINAL_TYPE (EguiPrompt, egui_prompt, EGUI, PROMPT, GObject)

struct _EguiPrompt {
  GObject parent_instance;

  gchar *title;
  gchar *message;
  gchar *description;
  gchar *warning;
  gchar *choice_label;
  gchar *caller_window;
  gchar *continue_label;
  gchar *cancel_label;
  gboolean choice_chosen;
  gboolean password_new;
  gint password_strength;

  gchar *password;
  GTask *task;
  GSubprocess *child;
  GCancellable *cancellable;
  gulong cancel_handler;
  GCancellable *caller_cancel;
  gulong caller_cancel_handler;
  gboolean confirming;
};

static void egui_prompt_prompt_iface (GcrPromptIface *iface);
static void egui_prompt_finalize (GObject *obj);

G_DEFINE_TYPE_WITH_CODE (EguiPrompt, egui_prompt, G_TYPE_OBJECT,
                         G_IMPLEMENT_INTERFACE (GCR_TYPE_PROMPT, egui_prompt_prompt_iface))

static void
secure_clear (gchar *str)
{
  if (str == NULL)
    return;

  gsize len = strlen (str);
  volatile unsigned char *p = (volatile unsigned char *)str;
  for (gsize i = 0; i < len; i++)
    p[i] = 0;
}

static void
secure_free (gchar *str)
{
  if (str == NULL)
    return;
  secure_clear (str);
  g_free (str);
}

static void
clear_password (EguiPrompt *self)
{
  secure_free (self->password);
  self->password = NULL;
}

static void
egui_prompt_set_property (GObject *obj,
                          guint prop_id,
                          const GValue *value,
                          GParamSpec *pspec)
{
  EguiPrompt *self = EGUI_PROMPT (obj);

  switch (prop_id) {
  case PROP_TITLE:
    g_free (self->title);
    self->title = g_value_dup_string (value);
    break;
  case PROP_MESSAGE:
    g_free (self->message);
    self->message = g_value_dup_string (value);
    break;
  case PROP_DESCRIPTION:
    g_free (self->description);
    self->description = g_value_dup_string (value);
    break;
  case PROP_WARNING:
    g_free (self->warning);
    self->warning = g_value_dup_string (value);
    break;
  case PROP_PASSWORD_NEW:
    self->password_new = g_value_get_boolean (value);
    break;
  case PROP_CHOICE_LABEL:
    g_free (self->choice_label);
    self->choice_label = g_value_dup_string (value);
    break;
  case PROP_CHOICE_CHOSEN:
    self->choice_chosen = g_value_get_boolean (value);
    break;
  case PROP_CALLER_WINDOW:
    g_free (self->caller_window);
    self->caller_window = g_value_dup_string (value);
    break;
  case PROP_CONTINUE_LABEL:
    g_free (self->continue_label);
    self->continue_label = g_value_dup_string (value);
    break;
  case PROP_CANCEL_LABEL:
    g_free (self->cancel_label);
    self->cancel_label = g_value_dup_string (value);
    break;
  default:
    G_OBJECT_WARN_INVALID_PROPERTY_ID (obj, prop_id, pspec);
    return;
  }

  g_object_notify (obj, pspec->name);
}

static void
egui_prompt_get_property (GObject *obj,
                          guint prop_id,
                          GValue *value,
                          GParamSpec *pspec)
{
  EguiPrompt *self = EGUI_PROMPT (obj);

  switch (prop_id) {
  case PROP_TITLE:
    g_value_set_string (value, self->title);
    break;
  case PROP_MESSAGE:
    g_value_set_string (value, self->message);
    break;
  case PROP_DESCRIPTION:
    g_value_set_string (value, self->description);
    break;
  case PROP_WARNING:
    g_value_set_string (value, self->warning);
    break;
  case PROP_PASSWORD_NEW:
    g_value_set_boolean (value, self->password_new);
    break;
  case PROP_PASSWORD_STRENGTH:
    g_value_set_int (value, self->password_strength);
    break;
  case PROP_CHOICE_LABEL:
    g_value_set_string (value, self->choice_label);
    break;
  case PROP_CHOICE_CHOSEN:
    g_value_set_boolean (value, self->choice_chosen);
    break;
  case PROP_CALLER_WINDOW:
    g_value_set_string (value, self->caller_window);
    break;
  case PROP_CONTINUE_LABEL:
    g_value_set_string (value, self->continue_label);
    break;
  case PROP_CANCEL_LABEL:
    g_value_set_string (value, self->cancel_label);
    break;
  default:
    G_OBJECT_WARN_INVALID_PROPERTY_ID (obj, prop_id, pspec);
    break;
  }
}

static void
egui_prompt_class_init (EguiPromptClass *klass)
{
  GObjectClass *object_class = G_OBJECT_CLASS (klass);

  object_class->set_property = egui_prompt_set_property;
  object_class->get_property = egui_prompt_get_property;
  object_class->finalize = egui_prompt_finalize;

  g_object_class_override_property (object_class, PROP_TITLE, "title");
  g_object_class_override_property (object_class, PROP_MESSAGE, "message");
  g_object_class_override_property (object_class, PROP_DESCRIPTION, "description");
  g_object_class_override_property (object_class, PROP_WARNING, "warning");
  g_object_class_override_property (object_class, PROP_PASSWORD_NEW, "password-new");
  g_object_class_override_property (object_class, PROP_PASSWORD_STRENGTH, "password-strength");
  g_object_class_override_property (object_class, PROP_CHOICE_LABEL, "choice-label");
  g_object_class_override_property (object_class, PROP_CHOICE_CHOSEN, "choice-chosen");
  g_object_class_override_property (object_class, PROP_CALLER_WINDOW, "caller-window");
  g_object_class_override_property (object_class, PROP_CONTINUE_LABEL, "continue-label");
  g_object_class_override_property (object_class, PROP_CANCEL_LABEL, "cancel-label");
}

static void
egui_prompt_init (EguiPrompt *self)
{
  self->password_strength = 0;
}

static void
egui_prompt_finalize (GObject *obj)
{
  EguiPrompt *self = EGUI_PROMPT (obj);

  clear_password (self);
  g_free (self->title);
  g_free (self->message);
  g_free (self->description);
  g_free (self->warning);
  g_free (self->choice_label);
  g_free (self->caller_window);
  g_free (self->continue_label);
  g_free (self->cancel_label);

  G_OBJECT_CLASS (egui_prompt_parent_class)->finalize (obj);
}

static void
append_percent_encoded (GString *out, const gchar *text)
{
  if (text == NULL)
    return;

  for (const gchar *p = text; *p != '\0'; p++) {
    switch (*p) {
    case '%':
      g_string_append (out, "%25");
      break;
    case '\r':
      g_string_append (out, "%0D");
      break;
    case '\n':
      g_string_append (out, "%0A");
      break;
    default:
      g_string_append_c (out, *p);
      break;
    }
  }
}

static void
append_command (GString *out, const gchar *command, const gchar *arg)
{
  g_string_append (out, command);
  g_string_append_c (out, ' ');
  append_percent_encoded (out, arg);
  g_string_append_c (out, '\n');
}

static gchar *
percent_decode (const gchar *text)
{
  GString *out = g_string_new (NULL);

  for (gsize i = 0; text[i] != '\0'; i++) {
    if (text[i] == '%' && text[i + 1] != '\0' && text[i + 2] != '\0') {
      gint high = g_ascii_xdigit_value (text[i + 1]);
      gint low = g_ascii_xdigit_value (text[i + 2]);
      if (high >= 0 && low >= 0) {
        g_string_append_c (out, (gchar)((high << 4) | low));
        i += 2;
        continue;
      }
    }
    g_string_append_c (out, text[i]);
  }

  return g_string_free (out, FALSE);
}

static gchar *
build_commands (EguiPrompt *self, gboolean confirm)
{
  GString *out = g_string_new (NULL);
  gchar *title = NULL;
  gchar *description = NULL;

  /* pinentry-egui derives its Wayland app_id from the window title and the
   * Hyprland rule matches app_id "pinentry-*"; keep that prefix and carry the
   * gcr title after it. */
  if (self->title != NULL && *self->title != '\0')
    title = g_strdup_printf ("pinentry-egui: %s", self->title);
  else
    title = g_strdup ("pinentry-egui");

  if (self->message != NULL && self->description != NULL)
    description = g_strdup_printf ("%s\n\n%s", self->message, self->description);
  else if (self->message != NULL)
    description = g_strdup (self->message);
  else if (self->description != NULL)
    description = g_strdup (self->description);
  else
    description = g_strdup ("");

  append_command (out, "SETTITLE", title);
  append_command (out, "SETDESC", description);
  append_command (out, "SETPROMPT", confirm ? "" : "Password:");
  append_command (out, "SETOK", self->continue_label != NULL ? self->continue_label : "");
  append_command (out, "SETCANCEL", self->cancel_label != NULL ? self->cancel_label : "");
  append_command (out, "SETERROR", self->warning != NULL ? self->warning : "");
  g_string_append (out, confirm ? "CONFIRM\n" : "GETPIN\n");
  g_string_append (out, "BYE\n");

  g_free (title);
  g_free (description);
  return g_string_free (out, FALSE);
}

typedef enum {
  PARSE_OK,
  PARSE_CANCELLED,
  PARSE_ERROR,
} ParseResult;

static ParseResult
parse_response (const gchar *output,
                gboolean confirm,
                gchar **password,
                GcrPromptReply *reply,
                GError **error)
{
  gchar **raw_lines = g_strsplit (output != NULL ? output : "", "\n", -1);
  GPtrArray *lines = g_ptr_array_new_with_free_func (g_free);

  for (guint i = 0; raw_lines[i] != NULL; i++) {
    gchar *line = g_strdup (raw_lines[i]);
    gsize len = strlen (line);
    while (len > 0 && (line[len - 1] == '\r' || line[len - 1] == '\n'))
      line[--len] = '\0';
    if (len > 0)
      g_ptr_array_add (lines, line);
    else
      g_free (line);
  }
  g_strfreev (raw_lines);

  guint needed = 1 + PROMPT_SET_COMMANDS + 1;
  if (lines->len < needed || !g_str_has_prefix (g_ptr_array_index (lines, 0), "OK")) {
    g_set_error (error, G_IO_ERROR, G_IO_ERROR_FAILED,
                 "pinentry-egui did not complete the Assuan handshake");
    g_ptr_array_unref (lines);
    return PARSE_ERROR;
  }

  for (guint i = 1; i <= PROMPT_SET_COMMANDS; i++) {
    const gchar *line = g_ptr_array_index (lines, i);
    if (!g_str_equal (line, "OK")) {
      g_set_error (error, G_IO_ERROR, G_IO_ERROR_FAILED,
                   "pinentry-egui rejected a SET command: %s", line);
      g_ptr_array_unref (lines);
      return PARSE_ERROR;
    }
  }

  const gchar *action = g_ptr_array_index (lines, 1 + PROMPT_SET_COMMANDS);
  ParseResult result = PARSE_OK;

  if (confirm) {
    if (g_str_equal (action, "OK")) {
      *reply = GCR_PROMPT_REPLY_CONTINUE;
    } else if (g_str_has_prefix (action, "ERR ")) {
      *reply = GCR_PROMPT_REPLY_CANCEL;
    } else {
      g_set_error (error, G_IO_ERROR, G_IO_ERROR_FAILED,
                   "unexpected CONFIRM response from pinentry-egui: %s", action);
      result = PARSE_ERROR;
    }
  } else {
    if (g_str_has_prefix (action, "D ")) {
      if (lines->len <= 2 + PROMPT_SET_COMMANDS ||
          !g_str_equal (g_ptr_array_index (lines, 2 + PROMPT_SET_COMMANDS), "OK")) {
        g_set_error (error, G_IO_ERROR, G_IO_ERROR_FAILED,
                     "pinentry-egui did not terminate the GETPIN data response");
        result = PARSE_ERROR;
      } else {
        *password = percent_decode (action + 2);
      }
    } else if (g_str_has_prefix (action, "ERR ")) {
      result = PARSE_CANCELLED;
    } else {
      g_set_error (error, G_IO_ERROR, G_IO_ERROR_FAILED,
                   "unexpected GETPIN response from pinentry-egui: %s", action);
      result = PARSE_ERROR;
    }
  }

  g_ptr_array_unref (lines);
  return result;
}

static void
on_prompt_cancelled (GCancellable *cancellable, gpointer user_data)
{
  EguiPrompt *self = user_data;
  (void)cancellable;

  if (self->child != NULL)
    g_subprocess_force_exit (self->child);
}

static void
on_caller_cancelled (GCancellable *cancellable, gpointer user_data)
{
  EguiPrompt *self = user_data;
  (void)cancellable;

  if (self->cancellable != NULL)
    g_cancellable_cancel (self->cancellable);
}

static void
clear_cancel_handlers (EguiPrompt *self)
{
  if (self->caller_cancel != NULL) {
    if (self->caller_cancel_handler != 0)
      g_cancellable_disconnect (self->caller_cancel, self->caller_cancel_handler);
    self->caller_cancel_handler = 0;
    g_clear_object (&self->caller_cancel);
  }

  if (self->cancellable != NULL && self->cancel_handler != 0) {
    g_signal_handler_disconnect (self->cancellable, self->cancel_handler);
    self->cancel_handler = 0;
  }
  g_clear_object (&self->cancellable);
}

static void
complete_task (EguiPrompt *self,
               GError *error,
               gboolean is_int,
               gint int_value,
               gboolean bool_value)
{
  clear_cancel_handlers (self);
  g_clear_object (&self->child);

  GTask *task = g_steal_pointer (&self->task);
  if (task == NULL)
    return;

  if (error != NULL)
    g_task_return_error (task, error);
  else if (is_int)
    g_task_return_int (task, int_value);
  else
    g_task_return_boolean (task, bool_value);
  g_object_unref (task);
}

static void
on_communicate (GObject *source,
                GAsyncResult *result,
                gpointer user_data)
{
  EguiPrompt *self = user_data;
  GSubprocess *child = G_SUBPROCESS (source);
  GError *error = NULL;
  gchar *out = NULL;
  gchar *err = NULL;
  gboolean ok = g_subprocess_communicate_utf8_finish (child, result, &out, &err, &error);

  if (!ok) {
    complete_task (self, error, FALSE, 0, FALSE);
    g_free (err);
    g_clear_object (&self);
    return;
  }

  gchar *password = NULL;
  GcrPromptReply reply = GCR_PROMPT_REPLY_CANCEL;
  ParseResult parsed = parse_response (out, self->confirming, &password, &reply, &error);
  secure_free (out);
  g_free (err);

  if (parsed == PARSE_ERROR) {
    secure_free (password);
    complete_task (self, error, FALSE, 0, FALSE);
  } else if (self->confirming) {
    complete_task (self, NULL, TRUE, parsed == PARSE_CANCELLED ? GCR_PROMPT_REPLY_CANCEL : reply, FALSE);
  } else if (parsed == PARSE_CANCELLED) {
    complete_task (self, NULL, FALSE, 0, FALSE);
  } else {
    clear_password (self);
    self->password = g_steal_pointer (&password);
    self->password_strength = (*self->password != '\0') ? 1 : 0;
    g_object_notify (G_OBJECT (self), "password-strength");
    complete_task (self, NULL, FALSE, 0, TRUE);
  }

  g_clear_object (&self);
}

static gboolean
start_prompt (EguiPrompt *self, gboolean confirm)
{
  GError *error = NULL;
  const gchar *argv[] = { PINENTRY_EGUI_PATH, NULL };

  self->confirming = confirm;

  self->child = g_subprocess_newv (argv,
                                   G_SUBPROCESS_FLAGS_STDIN_PIPE |
                                   G_SUBPROCESS_FLAGS_STDOUT_PIPE |
                                   G_SUBPROCESS_FLAGS_STDERR_PIPE,
                                   &error);
  if (self->child == NULL) {
    complete_task (self, error, FALSE, 0, FALSE);
    return FALSE;
  }

  gchar *commands = build_commands (self, confirm);
  g_subprocess_communicate_utf8_async (self->child, commands, self->cancellable,
                                       on_communicate, g_object_ref (self));
  g_free (commands);
  return TRUE;
}

static void
setup_cancel (EguiPrompt *self, GCancellable *caller)
{
  self->cancellable = g_cancellable_new ();
  self->cancel_handler = g_signal_connect (self->cancellable, "cancelled",
                                           G_CALLBACK (on_prompt_cancelled), self);
  if (caller != NULL) {
    self->caller_cancel = g_object_ref (caller);
    self->caller_cancel_handler = g_cancellable_connect (caller,
                                                          G_CALLBACK (on_caller_cancelled),
                                                          self, NULL);
  }
}

static gboolean
begin_prompt (EguiPrompt *self, GCancellable *cancellable, gboolean confirm,
              GAsyncReadyCallback callback, gpointer user_data,
              gsize source_tag)
{
  if (self->task != NULL) {
    GTask *busy = g_task_new (self, NULL, callback, user_data);
    g_task_return_new_error (busy, G_IO_ERROR, G_IO_ERROR_BUSY,
                             "a keyring prompt is already active");
    g_object_unref (busy);
    return FALSE;
  }

  clear_password (self);
  if (self->password_strength != 0) {
    self->password_strength = 0;
    g_object_notify (G_OBJECT (self), "password-strength");
  }

  GTask *task = g_task_new (self, NULL, callback, user_data);
  g_task_set_source_tag (task, GSIZE_TO_POINTER (source_tag));
  self->task = task;

  setup_cancel (self, cancellable);
  if (g_cancellable_is_cancelled (self->cancellable)) {
    complete_task (self,
                   g_error_new_literal (G_IO_ERROR, G_IO_ERROR_CANCELLED, "Prompt cancelled"),
                   FALSE, 0, FALSE);
    return FALSE;
  }

  return start_prompt (self, confirm);
}

static void
egui_prompt_password_async (GcrPrompt *prompt,
                            GCancellable *cancellable,
                            GAsyncReadyCallback callback,
                            gpointer user_data)
{
  begin_prompt (EGUI_PROMPT (prompt), cancellable, FALSE, callback, user_data,
                GPOINTER_TO_SIZE (egui_prompt_password_async));
}

static const gchar *
egui_prompt_password_finish (GcrPrompt *prompt,
                             GAsyncResult *result,
                             GError **error)
{
  EguiPrompt *self = EGUI_PROMPT (prompt);

  if (!g_task_is_valid (result, prompt))
    return NULL;
  if (!g_task_propagate_boolean (G_TASK (result), error))
    return NULL;
  return self->password;
}

static void
egui_prompt_confirm_async (GcrPrompt *prompt,
                           GCancellable *cancellable,
                           GAsyncReadyCallback callback,
                           gpointer user_data)
{
  begin_prompt (EGUI_PROMPT (prompt), cancellable, TRUE, callback, user_data,
                GPOINTER_TO_SIZE (egui_prompt_confirm_async));
}

static GcrPromptReply
egui_prompt_confirm_finish (GcrPrompt *prompt,
                            GAsyncResult *result,
                            GError **error)
{
  if (!g_task_is_valid (result, prompt))
    return GCR_PROMPT_REPLY_CANCEL;
  gint reply = g_task_propagate_int (G_TASK (result), error);
  if (reply < 0)
    return GCR_PROMPT_REPLY_CANCEL;
  return (GcrPromptReply)reply;
}

static void
egui_prompt_close (GcrPrompt *prompt)
{
  EguiPrompt *self = EGUI_PROMPT (prompt);

  if (self->cancellable != NULL)
    g_cancellable_cancel (self->cancellable);
  if (self->child != NULL)
    g_subprocess_force_exit (self->child);
  clear_password (self);
}

static void
egui_prompt_prompt_iface (GcrPromptIface *iface)
{
  iface->prompt_password_async = egui_prompt_password_async;
  iface->prompt_password_finish = egui_prompt_password_finish;
  iface->prompt_confirm_async = egui_prompt_confirm_async;
  iface->prompt_confirm_finish = egui_prompt_confirm_finish;
  iface->prompt_close = egui_prompt_close;
}

typedef struct {
  GcrSystemPrompter *prompter;
  GMainLoop *loop;
  gboolean registered;
  guint timeout_id;
} PrompterContext;

static gboolean
on_timeout (gpointer user_data)
{
  PrompterContext *ctx = user_data;

  g_debug ("%d second inactivity timeout, quitting", PROMPTER_TIMEOUT_SECONDS);
  ctx->timeout_id = 0;
  g_main_loop_quit (ctx->loop);
  return G_SOURCE_REMOVE;
}

static void
start_timeout (PrompterContext *ctx)
{
  if (g_getenv ("GCR_PERSIST") != NULL)
    return;
  if (ctx->timeout_id == 0)
    ctx->timeout_id = g_timeout_add_seconds (PROMPTER_TIMEOUT_SECONDS, on_timeout, ctx);
}

static void
stop_timeout (PrompterContext *ctx)
{
  if (ctx->timeout_id != 0) {
    g_source_remove (ctx->timeout_id);
    ctx->timeout_id = 0;
  }
}

static void
on_prompting_notify (GObject *obj, GParamSpec *pspec, gpointer user_data)
{
  PrompterContext *ctx = user_data;
  (void)pspec;

  if (gcr_system_prompter_get_prompting (GCR_SYSTEM_PROMPTER (obj)))
    stop_timeout (ctx);
  else
    start_timeout (ctx);
}

static void
on_bus_acquired (GDBusConnection *connection, const gchar *name, gpointer user_data)
{
  PrompterContext *ctx = user_data;

  g_debug ("bus acquired: %s", name);
  if (!ctx->registered) {
    gcr_system_prompter_register (ctx->prompter, connection);
    ctx->registered = TRUE;
  }
}

static void
on_name_acquired (GDBusConnection *connection, const gchar *name, gpointer user_data)
{
  (void)connection;
  (void)user_data;
  g_debug ("acquired name: %s", name);
}

static void
on_name_lost (GDBusConnection *connection, const gchar *name, gpointer user_data)
{
  PrompterContext *ctx = user_data;

  if (connection == NULL) {
    g_warning ("couldn't connect to session bus");
    g_main_loop_quit (ctx->loop);
  } else {
    g_debug ("lost name: %s", name);
  }
}

int
main (int argc, char **argv)
{
  PrompterContext ctx = { 0 };

  (void)argc;
  (void)argv;
  g_set_application_name ("gcr-prompter-egui");

  ctx.loop = g_main_loop_new (NULL, FALSE);
  ctx.prompter = gcr_system_prompter_new (GCR_SYSTEM_PROMPTER_SINGLE, egui_prompt_get_type ());
  g_signal_connect (ctx.prompter, "notify::prompting", G_CALLBACK (on_prompting_notify), &ctx);

  guint system_owner = g_bus_own_name (G_BUS_TYPE_SESSION,
                                       PROMPTER_SYSTEM_NAME,
                                       G_BUS_NAME_OWNER_FLAGS_REPLACE,
                                       on_bus_acquired, on_name_acquired, on_name_lost,
                                       &ctx, NULL);
  guint private_owner = g_bus_own_name (G_BUS_TYPE_SESSION,
                                        PROMPTER_PRIVATE_NAME,
                                        G_BUS_NAME_OWNER_FLAGS_REPLACE,
                                        on_bus_acquired, on_name_acquired, on_name_lost,
                                        &ctx, NULL);

  start_timeout (&ctx);
  g_main_loop_run (ctx.loop);

  if (ctx.registered)
    gcr_system_prompter_unregister (ctx.prompter, TRUE);

  g_bus_unown_name (system_owner);
  g_bus_unown_name (private_owner);
  g_clear_object (&ctx.prompter);
  g_main_loop_unref (ctx.loop);
  return 0;
}
