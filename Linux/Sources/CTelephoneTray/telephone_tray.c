//
//  telephone_tray.c
//  Telephone
//
//  StatusNotifierItem + com.canonical.dbusmenu over GDBus.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//

#include "telephone_tray.h"

#include <gio/gio.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <string.h>
#include <unistd.h>

#define SNI_PATH "/StatusNotifierItem"
#define MENU_PATH "/MenuBar"
#define WATCHER_NAME "org.kde.StatusNotifierWatcher"
#define WATCHER_PATH "/StatusNotifierWatcher"

static const char *introspection_xml =
    "<node>"
    " <interface name='org.kde.StatusNotifierItem'>"
    "  <property name='Category' type='s' access='read'/>"
    "  <property name='Id' type='s' access='read'/>"
    "  <property name='Title' type='s' access='read'/>"
    "  <property name='Status' type='s' access='read'/>"
    "  <property name='WindowId' type='i' access='read'/>"
    "  <property name='IconName' type='s' access='read'/>"
    "  <property name='IconThemePath' type='s' access='read'/>"
    "  <property name='IconPixmap' type='a(iiay)' access='read'/>"
    "  <property name='OverlayIconName' type='s' access='read'/>"
    "  <property name='AttentionIconName' type='s' access='read'/>"
    "  <property name='ToolTip' type='(sa(iiay)ss)' access='read'/>"
    "  <property name='ItemIsMenu' type='b' access='read'/>"
    "  <property name='Menu' type='o' access='read'/>"
    "  <method name='ContextMenu'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "  <method name='Activate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "  <method name='SecondaryActivate'><arg name='x' type='i' direction='in'/><arg name='y' type='i' direction='in'/></method>"
    "  <method name='Scroll'><arg name='delta' type='i' direction='in'/><arg name='orientation' type='s' direction='in'/></method>"
    "  <signal name='NewTitle'/><signal name='NewIcon'/><signal name='NewAttentionIcon'/>"
    "  <signal name='NewOverlayIcon'/><signal name='NewToolTip'/>"
    "  <signal name='NewStatus'><arg name='status' type='s'/></signal>"
    " </interface>"
    " <interface name='com.canonical.dbusmenu'>"
    "  <property name='Version' type='u' access='read'/>"
    "  <property name='TextDirection' type='s' access='read'/>"
    "  <property name='Status' type='s' access='read'/>"
    "  <property name='IconThemePath' type='as' access='read'/>"
    "  <method name='GetLayout'>"
    "   <arg type='i' name='parentId' direction='in'/><arg type='i' name='recursionDepth' direction='in'/>"
    "   <arg type='as' name='propertyNames' direction='in'/>"
    "   <arg type='u' name='revision' direction='out'/><arg type='(ia{sv}av)' name='layout' direction='out'/>"
    "  </method>"
    "  <method name='GetGroupProperties'>"
    "   <arg type='ai' name='ids' direction='in'/><arg type='as' name='propertyNames' direction='in'/>"
    "   <arg type='a(ia{sv})' name='properties' direction='out'/>"
    "  </method>"
    "  <method name='GetProperty'>"
    "   <arg type='i' name='id' direction='in'/><arg type='s' name='name' direction='in'/>"
    "   <arg type='v' name='value' direction='out'/>"
    "  </method>"
    "  <method name='Event'>"
    "   <arg type='i' name='id' direction='in'/><arg type='s' name='eventId' direction='in'/>"
    "   <arg type='v' name='data' direction='in'/><arg type='u' name='timestamp' direction='in'/>"
    "  </method>"
    "  <method name='EventGroup'>"
    "   <arg type='a(isvu)' name='events' direction='in'/><arg type='ai' name='idErrors' direction='out'/>"
    "  </method>"
    "  <method name='AboutToShow'>"
    "   <arg type='i' name='id' direction='in'/><arg type='b' name='needUpdate' direction='out'/>"
    "  </method>"
    "  <method name='AboutToShowGroup'>"
    "   <arg type='ai' name='ids' direction='in'/><arg type='ai' name='updatesNeeded' direction='out'/>"
    "   <arg type='ai' name='idErrors' direction='out'/>"
    "  </method>"
    "  <signal name='ItemsPropertiesUpdated'>"
    "   <arg type='a(ia{sv})' name='updatedProps'/><arg type='a(ias)' name='removedProps'/>"
    "  </signal>"
    "  <signal name='LayoutUpdated'><arg type='u' name='revision'/><arg type='i' name='parent'/></signal>"
    "  <signal name='ItemActivationRequested'><arg type='i' name='id'/><arg type='u' name='timestamp'/></signal>"
    " </interface>"
    "</node>";

static struct {
    GDBusConnection *bus;
    GDBusNodeInfo *node;
    guint sni_reg, menu_reg, owner_id, watch_id, host_sub;
    char *bus_name;
    char *id, *title, *icon_name, *icon_theme_path;
    GVariant *pixmaps; // a(iiay), floating ref sunk
    char *status;
    bool online_visible, online, autostart;
    guint32 revision;
    bool registered, have_name, watcher_present;
    ttray_config config;
} tray;

// MARK: - Icon

static GVariant *pixmap_variant(const char *file) {
    GVariantBuilder b;
    g_variant_builder_init(&b, G_VARIANT_TYPE("a(iiay)"));
    static const int sizes[] = {16, 22, 24, 32, 48, 64};
    for (unsigned i = 0; file && i < G_N_ELEMENTS(sizes); i++) {
        GError *error = NULL;
        GdkPixbuf *pb = gdk_pixbuf_new_from_file_at_scale(file, sizes[i], sizes[i], TRUE, &error);
        if (!pb) { g_clear_error(&error); continue; }
        if (!gdk_pixbuf_get_has_alpha(pb)) {
            GdkPixbuf *a = gdk_pixbuf_add_alpha(pb, FALSE, 0, 0, 0);
            g_object_unref(pb);
            pb = a;
        }
        int w = gdk_pixbuf_get_width(pb), h = gdk_pixbuf_get_height(pb), stride = gdk_pixbuf_get_rowstride(pb);
        const guchar *px = gdk_pixbuf_read_pixels(pb);
        guchar *argb = g_malloc((gsize)w * h * 4);
        for (int y = 0; y < h; y++) {
            for (int x = 0; x < w; x++) {
                const guchar *s = px + y * stride + x * 4; // RGBA
                guchar *d = argb + (y * w + x) * 4;        // ARGB, network byte order
                d[0] = s[3]; d[1] = s[0]; d[2] = s[1]; d[3] = s[2];
            }
        }
        GVariant *bytes = g_variant_new_from_data(G_VARIANT_TYPE("ay"), argb, (gsize)w * h * 4, TRUE, g_free, argb);
        g_variant_builder_add(&b, "(ii@ay)", w, h, bytes);
        g_object_unref(pb);
    }
    return g_variant_ref_sink(g_variant_builder_end(&b));
}

// MARK: - Menu

static GVariant *menu_item(int id, const char *label, bool enabled, bool visible, const char *toggle, int toggle_state) {
    GVariantBuilder props;
    g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
    if (label) g_variant_builder_add(&props, "{sv}", "label", g_variant_new_string(label));
    else g_variant_builder_add(&props, "{sv}", "type", g_variant_new_string("separator"));
    if (!enabled) g_variant_builder_add(&props, "{sv}", "enabled", g_variant_new_boolean(FALSE));
    if (!visible) g_variant_builder_add(&props, "{sv}", "visible", g_variant_new_boolean(FALSE));
    if (toggle) {
        g_variant_builder_add(&props, "{sv}", "toggle-type", g_variant_new_string(toggle));
        g_variant_builder_add(&props, "{sv}", "toggle-state", g_variant_new_int32(toggle_state));
    }
    GVariantBuilder children;
    g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
    return g_variant_new("(ia{sv}av)", id, &props, &children);
}

static GVariant *menu_layout(void) {
    GVariantBuilder props, children;
    g_variant_builder_init(&props, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&props, "{sv}", "children-display", g_variant_new_string("submenu"));
    g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
    g_variant_builder_add(&children, "v", menu_item(TTRAY_ITEM_SHOW, "Show Telephone", true, true, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(10, NULL, true, true, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(TTRAY_ITEM_STATUS, tray.status ? tray.status : "Telephone", false, true, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(TTRAY_ITEM_ONLINE, tray.online ? "Go Offline" : "Go Online", true,
                                                    tray.online_visible, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(11, NULL, true, true, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(TTRAY_ITEM_AUTOSTART, "Start at Login", true, true, "checkmark",
                                                    tray.autostart ? 1 : 0));
    g_variant_builder_add(&children, "v", menu_item(12, NULL, true, true, NULL, 0));
    g_variant_builder_add(&children, "v", menu_item(TTRAY_ITEM_QUIT, "Quit", true, true, NULL, 0));
    return g_variant_new("(ia{sv}av)", 0, &props, &children);
}

// Finds an item (or the root) in the current layout and returns its properties dictionary.
static GVariant *item_properties(int id) {
    GVariant *layout = g_variant_ref_sink(menu_layout());
    GVariant *result = NULL;
    if (id == 0) {
        result = g_variant_get_child_value(layout, 1);
    } else {
        GVariant *children = g_variant_get_child_value(layout, 2);
        for (gsize i = 0; i < g_variant_n_children(children) && !result; i++) {
            GVariant *boxed = g_variant_get_child_value(children, i);
            GVariant *child = g_variant_get_variant(boxed);
            gint32 child_id;
            g_variant_get_child(child, 0, "i", &child_id);
            if (child_id == id) result = g_variant_get_child_value(child, 1);
            g_variant_unref(child);
            g_variant_unref(boxed);
        }
        g_variant_unref(children);
    }
    g_variant_unref(layout);
    return result;
}

static void emit_event(int event) {
    if (tray.config.on_event) tray.config.on_event(event, tray.config.user_data);
}

static void handle_menu_event(int id, const char *event_id) {
    if (strcmp(event_id, "clicked") != 0) return;
    // Let the menu close before the app reacts (some hosts grab the pointer until the call returns).
    switch (id) {
    case TTRAY_ITEM_SHOW: case TTRAY_ITEM_ONLINE: case TTRAY_ITEM_AUTOSTART: case TTRAY_ITEM_QUIT:
        emit_event(id);
        break;
    default:
        break;
    }
}

// MARK: - D-Bus vtables

static GVariant *sni_get_property(GDBusConnection *c, const gchar *sender, const gchar *path, const gchar *iface,
                                  const gchar *name, GError **error, gpointer data) {
    (void)c; (void)sender; (void)path; (void)iface; (void)error; (void)data;
    if (!strcmp(name, "Category")) return g_variant_new_string("Communications");
    if (!strcmp(name, "Id")) return g_variant_new_string(tray.id);
    if (!strcmp(name, "Title")) return g_variant_new_string(tray.title);
    if (!strcmp(name, "Status")) return g_variant_new_string("Active");
    if (!strcmp(name, "WindowId")) return g_variant_new_int32(0);
    if (!strcmp(name, "IconName")) return g_variant_new_string(tray.icon_name);
    if (!strcmp(name, "IconThemePath")) return g_variant_new_string(tray.icon_theme_path ? tray.icon_theme_path : "");
    if (!strcmp(name, "IconPixmap")) return g_variant_ref(tray.pixmaps);
    if (!strcmp(name, "OverlayIconName") || !strcmp(name, "AttentionIconName")) return g_variant_new_string("");
    if (!strcmp(name, "ToolTip")) {
        GVariantBuilder empty;
        g_variant_builder_init(&empty, G_VARIANT_TYPE("a(iiay)"));
        return g_variant_new("(sa(iiay)ss)", tray.icon_name, &empty, tray.title, tray.status ? tray.status : "");
    }
    if (!strcmp(name, "ItemIsMenu")) return g_variant_new_boolean(FALSE);
    if (!strcmp(name, "Menu")) return g_variant_new_object_path(MENU_PATH);
    return NULL;
}

static void sni_method(GDBusConnection *c, const gchar *sender, const gchar *path, const gchar *iface,
                       const gchar *method, GVariant *params, GDBusMethodInvocation *inv, gpointer data) {
    (void)c; (void)sender; (void)path; (void)iface; (void)params; (void)data;
    g_dbus_method_invocation_return_value(inv, NULL);
    if (!strcmp(method, "Activate")) emit_event(TTRAY_ACTIVATE);
    else if (!strcmp(method, "SecondaryActivate")) emit_event(TTRAY_ITEM_SHOW);
    // ContextMenu: hosts that support dbusmenu show the menu themselves. Scroll: nothing to do.
}

static GVariant *menu_get_property(GDBusConnection *c, const gchar *sender, const gchar *path, const gchar *iface,
                                   const gchar *name, GError **error, gpointer data) {
    (void)c; (void)sender; (void)path; (void)iface; (void)error; (void)data;
    if (!strcmp(name, "Version")) return g_variant_new_uint32(3);
    if (!strcmp(name, "TextDirection")) return g_variant_new_string("ltr");
    if (!strcmp(name, "Status")) return g_variant_new_string("normal");
    if (!strcmp(name, "IconThemePath")) {
        const char *paths[] = {tray.icon_theme_path, NULL};
        return g_variant_new_strv(tray.icon_theme_path ? paths : NULL, tray.icon_theme_path ? 1 : 0);
    }
    return NULL;
}

static void menu_method(GDBusConnection *c, const gchar *sender, const gchar *path, const gchar *iface,
                        const gchar *method, GVariant *params, GDBusMethodInvocation *inv, gpointer data) {
    (void)c; (void)sender; (void)path; (void)iface; (void)data;
    if (!strcmp(method, "GetLayout")) {
        gint32 parent;
        g_variant_get_child(params, 0, "i", &parent);
        GVariant *layout;
        if (parent == 0) {
            layout = menu_layout();
        } else {
            GVariant *props = item_properties(parent);
            GVariantBuilder children;
            g_variant_builder_init(&children, G_VARIANT_TYPE("av"));
            layout = g_variant_new("(i@a{sv}av)", parent, props ? props : g_variant_new_array(G_VARIANT_TYPE("{sv}"), NULL, 0), &children);
            if (props) g_variant_unref(props);
        }
        g_dbus_method_invocation_return_value(inv, g_variant_new("(u@(ia{sv}av))", tray.revision, layout));
    } else if (!strcmp(method, "GetGroupProperties")) {
        GVariantIter *ids;
        g_variant_get(params, "(aias)", &ids, NULL);
        GVariantBuilder out;
        g_variant_builder_init(&out, G_VARIANT_TYPE("a(ia{sv})"));
        gint32 id;
        while (g_variant_iter_next(ids, "i", &id)) {
            GVariant *props = item_properties(id);
            if (props) {
                g_variant_builder_add(&out, "(i@a{sv})", id, props);
                g_variant_unref(props);
            }
        }
        g_variant_iter_free(ids);
        g_dbus_method_invocation_return_value(inv, g_variant_new("(a(ia{sv}))", &out));
    } else if (!strcmp(method, "GetProperty")) {
        gint32 id;
        const char *name;
        g_variant_get(params, "(i&s)", &id, &name);
        GVariant *props = item_properties(id);
        GVariant *value = props ? g_variant_lookup_value(props, name, NULL) : NULL;
        if (props) g_variant_unref(props);
        if (value) g_dbus_method_invocation_return_value(inv, g_variant_new("(v)", value));
        else g_dbus_method_invocation_return_dbus_error(inv, "com.canonical.dbusmenu.Error", "No such property");
        if (value) g_variant_unref(value);
    } else if (!strcmp(method, "Event")) {
        gint32 id;
        const char *event_id;
        g_variant_get(params, "(i&svu)", &id, &event_id, NULL, NULL);
        g_dbus_method_invocation_return_value(inv, NULL);
        handle_menu_event(id, event_id);
    } else if (!strcmp(method, "EventGroup")) {
        GVariantIter *events;
        g_variant_get(params, "(a(isvu))", &events);
        GVariantBuilder errors;
        g_variant_builder_init(&errors, G_VARIANT_TYPE("ai"));
        g_dbus_method_invocation_return_value(inv, g_variant_new("(ai)", &errors));
        gint32 id;
        const char *event_id;
        GVariant *payload;
        guint32 ts;
        while (g_variant_iter_next(events, "(i&svu)", &id, &event_id, &payload, &ts)) {
            handle_menu_event(id, event_id);
            g_variant_unref(payload);
        }
        g_variant_iter_free(events);
    } else if (!strcmp(method, "AboutToShow")) {
        g_dbus_method_invocation_return_value(inv, g_variant_new("(b)", FALSE));
    } else if (!strcmp(method, "AboutToShowGroup")) {
        GVariantBuilder a, b;
        g_variant_builder_init(&a, G_VARIANT_TYPE("ai"));
        g_variant_builder_init(&b, G_VARIANT_TYPE("ai"));
        g_dbus_method_invocation_return_value(inv, g_variant_new("(aiai)", &a, &b));
    } else {
        g_dbus_method_invocation_return_dbus_error(inv, "org.freedesktop.DBus.Error.UnknownMethod", method);
    }
}

static const GDBusInterfaceVTable sni_vtable = {sni_method, sni_get_property, NULL, {0}};
static const GDBusInterfaceVTable menu_vtable = {menu_method, menu_get_property, NULL, {0}};

// MARK: - Watcher

static void set_available(bool available) {
    if (tray.registered == available) return;
    tray.registered = available;
    if (tray.config.on_host) tray.config.on_host(available, tray.config.user_data);
}

static void register_done(GObject *source, GAsyncResult *res, gpointer data) {
    (void)data;
    GError *error = NULL;
    GVariant *ret = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), res, &error);
    if (ret) {
        g_variant_unref(ret);
        set_available(true);
    } else {
        g_warning("Telephone: tray icon not registered: %s", error->message);
        g_clear_error(&error);
        set_available(false);
    }
}

static void register_with_watcher(void) {
    if (!tray.watcher_present || !tray.have_name) return;
    g_dbus_connection_call(tray.bus, WATCHER_NAME, WATCHER_PATH, WATCHER_NAME, "RegisterStatusNotifierItem",
                           g_variant_new("(s)", tray.bus_name), NULL, G_DBUS_CALL_FLAGS_NONE, 5000, NULL,
                           register_done, NULL);
}

static void watcher_appeared(GDBusConnection *c, const gchar *name, const gchar *owner, gpointer data) {
    (void)c; (void)name; (void)owner; (void)data;
    tray.watcher_present = true;
    register_with_watcher();
}

static void watcher_vanished(GDBusConnection *c, const gchar *name, gpointer data) {
    (void)c; (void)name; (void)data;
    tray.watcher_present = false;
    set_available(false);
}

static void host_registered(GDBusConnection *c, const gchar *sender, const gchar *path, const gchar *iface,
                            const gchar *signal, GVariant *params, gpointer data) {
    (void)c; (void)sender; (void)path; (void)iface; (void)signal; (void)params; (void)data;
    register_with_watcher();
}

static void name_acquired(GDBusConnection *c, const gchar *name, gpointer data) {
    (void)c; (void)name; (void)data;
    tray.have_name = true;
    register_with_watcher();
}

// MARK: - API

bool ttray_start(const ttray_config *config) {
    if (tray.bus) return true;
    GError *error = NULL;
    tray.bus = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    if (!tray.bus) {
        g_clear_error(&error);
        return false;
    }
    tray.config = *config;
    tray.id = g_strdup(config->id);
    tray.title = g_strdup(config->title);
    tray.icon_name = g_strdup(config->icon_name);
    tray.icon_theme_path = config->icon_theme_path && *config->icon_theme_path ? g_strdup(config->icon_theme_path) : NULL;
    tray.pixmaps = pixmap_variant(config->icon_file);
    tray.status = g_strdup(config->title);
    tray.revision = 1;
    tray.node = g_dbus_node_info_new_for_xml(introspection_xml, NULL);
    tray.sni_reg = g_dbus_connection_register_object(tray.bus, SNI_PATH, tray.node->interfaces[0], &sni_vtable,
                                                     NULL, NULL, NULL);
    tray.menu_reg = g_dbus_connection_register_object(tray.bus, MENU_PATH, tray.node->interfaces[1], &menu_vtable,
                                                      NULL, NULL, NULL);
    tray.bus_name = g_strdup_printf("org.kde.StatusNotifierItem-%d-1", (int)getpid());
    tray.owner_id = g_bus_own_name_on_connection(tray.bus, tray.bus_name, G_BUS_NAME_OWNER_FLAGS_NONE,
                                                 name_acquired, NULL, NULL, NULL);
    tray.watch_id = g_bus_watch_name_on_connection(tray.bus, WATCHER_NAME, G_BUS_NAME_WATCHER_FLAGS_NONE,
                                                   watcher_appeared, watcher_vanished, NULL, NULL);
    tray.host_sub = g_dbus_connection_signal_subscribe(tray.bus, NULL, WATCHER_NAME,
                                                       "StatusNotifierHostRegistered", WATCHER_PATH, NULL,
                                                       G_DBUS_SIGNAL_FLAGS_NONE, host_registered, NULL, NULL);
    return true;
}

bool ttray_is_available(void) { return tray.registered; }

void ttray_set_state(const char *status, bool online_visible, bool online, bool autostart) {
    if (!tray.bus) return;
    bool changed_status = g_strcmp0(status, tray.status) != 0;
    if (!changed_status && online_visible == tray.online_visible && online == tray.online && autostart == tray.autostart)
        return;
    g_free(tray.status);
    tray.status = g_strdup(status);
    tray.online_visible = online_visible;
    tray.online = online;
    tray.autostart = autostart;
    tray.revision++;
    g_dbus_connection_emit_signal(tray.bus, NULL, MENU_PATH, "com.canonical.dbusmenu", "LayoutUpdated",
                                  g_variant_new("(ui)", tray.revision, 0), NULL);
    if (changed_status)
        g_dbus_connection_emit_signal(tray.bus, NULL, SNI_PATH, "org.kde.StatusNotifierItem", "NewToolTip", NULL, NULL);
}

void ttray_stop(void) {
    if (!tray.bus) return;
    g_dbus_connection_signal_unsubscribe(tray.bus, tray.host_sub);
    g_bus_unwatch_name(tray.watch_id);
    g_bus_unown_name(tray.owner_id);
    g_dbus_connection_unregister_object(tray.bus, tray.sni_reg);
    g_dbus_connection_unregister_object(tray.bus, tray.menu_reg);
    g_dbus_connection_flush_sync(tray.bus, NULL, NULL);
    g_dbus_node_info_unref(tray.node);
    g_variant_unref(tray.pixmaps);
    g_free(tray.bus_name); g_free(tray.id); g_free(tray.title); g_free(tray.icon_name);
    g_free(tray.icon_theme_path); g_free(tray.status);
    g_object_unref(tray.bus);
    memset(&tray, 0, sizeof(tray));
}
