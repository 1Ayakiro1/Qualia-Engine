#include "fl_native_vsync.h"
#include "frame_time.h"
#include <gdk/gdkwayland.h>

#include <deque>
#include <cstdlib>
#include <mutex>
#include <utility>

// GTK access and OnVsync occur only on the engine's platform thread.
// request() is thread-safe: Flutter can invoke it on its own UI thread.
struct FlNativeVsync {
  GMainContext* context = g_main_context_ref_thread_default();
  GWeakRef widget;
  FlutterEngine engine = nullptr;
  FlutterEngineProcTable* api = nullptr;
  std::mutex mutex;
  std::deque<intptr_t> pending;
  GSource* dispatch = nullptr;
  GSource* deadline = nullptr;
  gint64 previous = 0;
  gint64 period = 0;
  guint tick = 0;
  gulong unmap = 0;
  bool stopping = false;
  int64_t logged_interval = 0;
};

static void deliver(FlNativeVsync* self, GdkFrameClock* clock) {
  if (!self->engine) return;
  std::deque<intptr_t> batons;
  {
    std::lock_guard<std::mutex> lock(self->mutex);
    batons.swap(self->pending);
  }
  if (batons.empty()) return;
  const gint64 now = g_get_monotonic_time();
  gint64 frame = now, interval = 0, target = 0;
  if (self->deadline) {
    frame = self->previous;
    interval = self->period;
    target = frame + interval;
  } else if (clock) {
    frame = gdk_frame_clock_get_frame_time(clock);
    gdk_frame_clock_get_refresh_info(clock, now, &interval, &target);
  }
  const auto times = qualia::frame_time(self->api->GetCurrentTime(), now,
                                       frame, target, interval);
  for (intptr_t baton : batons) {
    if (self->api->OnVsync(self->engine, baton, times.start, times.target) != kSuccess) {
      g_warning("Qualia native vsync: OnVsync failed");
    }
  }
  if (interval > 0 &&
      (self->logged_interval == 0 ||
       std::abs(interval - self->logged_interval) > self->logged_interval / 100)) {
    self->logged_interval = interval;
    g_message("Qualia native vsync: %s %.2f Hz (%" G_GINT64_FORMAT " us)",
              self->deadline ? "monitor pacing" : "GTK frame clock", 1000000.0 / interval, interval);
  }
}

static gboolean tick_cb(GtkWidget*, GdkFrameClock* clock, gpointer data) {
  auto* self = static_cast<FlNativeVsync*>(data);
  self->tick = 0;
  deliver(self, clock);
  // One native tick per engine request; no continuous idle rendering.
  return G_SOURCE_REMOVE;
}

static void cancel_deadline(FlNativeVsync* self) {
  if (self->deadline) {
    g_source_destroy(self->deadline);
    g_source_unref(self->deadline);
    self->deadline = nullptr;
  }
  self->previous = 0;
}

static gboolean deadline_cb(gpointer data) {
  auto* self = static_cast<FlNativeVsync*>(data);
  deliver(self, nullptr);
  g_source_unref(self->deadline);
  self->deadline = nullptr;
  return G_SOURCE_REMOVE;
}

static gint64 fallback_period(GtkWidget* widget) {
  if (!GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(widget))) return 0;
  auto* window = gtk_widget_get_window(widget);
  auto* clock = gtk_widget_get_frame_clock(widget);
  if (!clock || !window) return 0;
  gint64 interval = 0, target = 0;
  gdk_frame_clock_get_refresh_info(clock, g_get_monotonic_time(), &interval, &target);
  auto* monitor = gdk_display_get_monitor_at_window(gtk_widget_get_display(widget), window);
  return monitor ? qualia::monitor_period(interval, gdk_monitor_get_refresh_rate(monitor)) : 0;
}

void fl_native_vsync_configure_input(GtkWidget* widget, gpointer) {
  // GTK 3 normally coalesces motion events on its own (often 60 Hz) clock.
  // Flutter already batches pointer-driven paints on the engine frame clock.
  if (GDK_IS_WAYLAND_DISPLAY(gtk_widget_get_display(widget)) &&
      g_strcmp0(g_getenv("QUALIA_NATIVE_VSYNC"), "0") != 0) {
    gdk_window_set_event_compression(gtk_widget_get_window(widget), FALSE);
  }
}

void fl_native_vsync_present(GtkWidget* widget) {
  // GTK's queued draw uses the same 60 Hz fallback as its tick callbacks.
  // Consume the damage on the GTK thread when the new Flutter frame is ready.
  if (!gtk_widget_get_mapped(widget) || !fallback_period(widget) ||
      g_strcmp0(g_getenv("QUALIA_NATIVE_VSYNC"), "0") == 0) return;
  G_GNUC_BEGIN_IGNORE_DEPRECATIONS
  gdk_window_process_updates(gtk_widget_get_window(widget), TRUE);
  G_GNUC_END_IGNORE_DEPRECATIONS
}

static void unmap_cb(GtkWidget* widget, gpointer data) {
  auto* self = static_cast<FlNativeVsync*>(data);
  cancel_deadline(self);
  if (self->tick) {
    gtk_widget_remove_tick_callback(widget, self->tick);
    self->tick = 0;
  }
  // Hidden windows do not receive GTK ticks. Complete the outstanding baton
  // once so bootstrap/unmap cannot deadlock; this is not a background timer.
  deliver(self, nullptr);
}

static gboolean dispatch_cb(gpointer data) {
  auto* self = static_cast<FlNativeVsync*>(data);
  {
    std::lock_guard<std::mutex> lock(self->mutex);
    g_source_unref(self->dispatch);
    self->dispatch = nullptr;
    if (self->stopping || self->pending.empty()) return G_SOURCE_REMOVE;
  }
  g_autoptr(GtkWidget) widget = GTK_WIDGET(g_weak_ref_get(&self->widget));
  if (widget && gtk_widget_get_mapped(widget)) {
    if (self->tick || self->deadline) return G_SOURCE_REMOVE;
    self->period = fallback_period(widget);
    if (self->period) {
      self->previous = qualia::next_frame(g_get_monotonic_time(), self->previous, self->period);
      self->deadline = g_timeout_source_new(0);
      g_source_set_ready_time(self->deadline, self->previous);
      g_source_set_priority(self->deadline, G_PRIORITY_HIGH);
      g_source_set_callback(self->deadline, deadline_cb, self, nullptr);
      g_source_attach(self->deadline, self->context);
    } else {
      self->previous = 0;
      self->tick = gtk_widget_add_tick_callback(widget, tick_cb, self, nullptr);
    }
  } else {
    deliver(self, nullptr);
  }
  return G_SOURCE_REMOVE;
}

FlNativeVsync* fl_native_vsync_new() {
  auto* self = new FlNativeVsync();
  g_weak_ref_init(&self->widget, nullptr);
  return self;
}

void fl_native_vsync_set_widget(FlNativeVsync* self, GtkWidget* widget) {
  g_autoptr(GtkWidget) previous = GTK_WIDGET(g_weak_ref_get(&self->widget));
  if (previous) {
    if (self->tick) gtk_widget_remove_tick_callback(previous, self->tick);
    if (self->unmap) g_signal_handler_disconnect(previous, self->unmap);
  }
  self->tick = 0;
  self->unmap = 0;
  cancel_deadline(self);
  g_weak_ref_set(&self->widget, widget);
  if (widget) self->unmap = g_signal_connect(widget, "unmap", G_CALLBACK(unmap_cb), self);
}

void fl_native_vsync_set_engine(FlNativeVsync* self,
                                FlutterEngine engine,
                                FlutterEngineProcTable* api) {
  self->engine = engine;
  self->api = api;
  if (g_strcmp0(g_getenv("QUALIA_NATIVE_VSYNC"), "0") == 0) {
    g_message("Qualia native vsync: disabled (Flutter fallback)");
  } else {
    g_message("Qualia native vsync: enabled (GTK frame clock, no fixed FPS cap)");
  }
}

void fl_native_vsync_request(FlNativeVsync* self, intptr_t baton) {
  std::lock_guard<std::mutex> lock(self->mutex);
  self->pending.push_back(baton);
  if (self->stopping || self->dispatch) return;
  // invoke() may run synchronously on the caller; a source always rethreads.
  self->dispatch = g_idle_source_new();
  g_source_set_priority(self->dispatch, G_PRIORITY_HIGH);
  g_source_set_callback(self->dispatch, dispatch_cb, self, nullptr);
  g_source_attach(self->dispatch, self->context);
}

void fl_native_vsync_shutdown(FlNativeVsync* self) {
  {
    std::lock_guard<std::mutex> lock(self->mutex);
    self->stopping = true;
    if (self->dispatch) {
      g_source_destroy(self->dispatch);
      g_source_unref(self->dispatch);
      self->dispatch = nullptr;
    }
  }
  fl_native_vsync_set_widget(self, nullptr);
  deliver(self, nullptr);
}

void fl_native_vsync_free(FlNativeVsync* self) {
  if (!self) return;
  fl_native_vsync_shutdown(self);
  g_weak_ref_clear(&self->widget);
  g_main_context_unref(self->context);
  delete self;
}

void fl_native_vsync_engine_stopped(FlNativeVsync* self) {
  self->engine = nullptr;
  self->api = nullptr;
}
