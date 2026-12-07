#include <gtk/gtk.h>

static void record(const gchar *dir, const gchar *name, const gchar *value) {
    gchar *path = g_build_filename(dir, name, NULL);
    if (!g_file_set_contents(path, value, -1, NULL))
        g_error("fixture could not record %s", name);
    g_free(path);
}

static gboolean seeded = FALSE;

static gboolean paint(GtkWidget *widget, cairo_t *cr, gpointer dir) {
    (void)widget;
    cairo_set_source_rgb(cr, 24.0 / 255, 104.0 / 255, 184.0 / 255);
    cairo_paint(cr);
    GtkWidget *focused = gtk_window_get_focus(GTK_WINDOW(gtk_widget_get_toplevel(widget)));
    if (focused && gtk_widget_has_focus(focused)) {
        if (!seeded && GTK_IS_EDITABLE(focused)) {
            seeded = TRUE;
            gtk_editable_select_region(GTK_EDITABLE(focused), 0, -1);
        }
        record(dir, "ready", "focused\n");
    }
    return TRUE;
}

static void text_changed(GtkEditable *entry, gpointer dir) {
    record(dir, "entry", gtk_entry_get_text(GTK_ENTRY(entry)));
}

static gboolean clicked(GtkWidget *widget, GdkEventButton *event, gpointer dir) {
    (void)widget;
    gchar *summary = g_strdup_printf("button=%u x=%.0f y=%.0f\n", event->button, event->x, event->y);
    record(dir, "click", summary);
    g_free(summary);
    return FALSE;
}

static gboolean keyboard(GtkWidget *widget, GdkEventKey *event, gpointer dir) {
    (void)widget;
    if (event->keyval == GDK_KEY_Control_R) {
        if (event->type == GDK_KEY_PRESS)
            record(dir, "ctrl", "down\n");
        else {
            gchar *path = g_build_filename(dir, "ctrl", NULL);
            gchar *prior = NULL;
            if (g_file_get_contents(path, &prior, NULL, NULL) && g_str_equal(prior, "down\n"))
                record(dir, "ctrl", "down\nup\n");
            else
                record(dir, "ctrl", "up\n");
            g_free(prior);
            g_free(path);
        }
    }
    return FALSE;
}

int main(int argc, char **argv) {
    if (argc != 2)
        return 2;
    gtk_init(&argc, &argv);
    g_set_application_name("Friday Linux Fixture");
    GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    GtkWidget *box = gtk_box_new(GTK_ORIENTATION_VERTICAL, 0);
    GtkWidget *drawing = gtk_drawing_area_new();
    GtkWidget *entry = gtk_entry_new();
    gtk_window_set_title(GTK_WINDOW(window), "Friday Linux Fixture");
    gtk_window_fullscreen(GTK_WINDOW(window));
    gtk_container_add(GTK_CONTAINER(window), box);
    gtk_box_pack_start(GTK_BOX(box), drawing, TRUE, TRUE, 0);
    gtk_box_pack_start(GTK_BOX(box), entry, FALSE, TRUE, 0);
    gtk_entry_set_text(GTK_ENTRY(entry), "fixture seed");
    text_changed(GTK_EDITABLE(entry), argv[1]);
    gtk_widget_add_events(window, GDK_BUTTON_PRESS_MASK | GDK_POINTER_MOTION_MASK);
    gtk_widget_add_events(drawing, GDK_BUTTON_PRESS_MASK | GDK_POINTER_MOTION_MASK);
    g_signal_connect(drawing, "draw", G_CALLBACK(paint), argv[1]);
    g_signal_connect(window, "button-press-event", G_CALLBACK(clicked), argv[1]);
    g_signal_connect(drawing, "button-press-event", G_CALLBACK(clicked), argv[1]);
    g_signal_connect(entry, "changed", G_CALLBACK(text_changed), argv[1]);
    g_signal_connect(window, "key-press-event", G_CALLBACK(keyboard), argv[1]);
    g_signal_connect(window, "key-release-event", G_CALLBACK(keyboard), argv[1]);
    g_signal_connect(window, "destroy", G_CALLBACK(gtk_main_quit), NULL);
    gtk_widget_show_all(window);
    gtk_widget_grab_focus(entry);
    gtk_editable_select_region(GTK_EDITABLE(entry), 0, -1);
    gtk_main();
    return 0;
}
