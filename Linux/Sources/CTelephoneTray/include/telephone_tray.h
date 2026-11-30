//
//  telephone_tray.h
//  Telephone
//
//  A system tray icon for Linux desktops: a StatusNotifierItem (org.kde.StatusNotifierItem) with a
//  com.canonical.dbusmenu menu, over GDBus. Works with KDE Plasma, XFCE, Cinnamon, MATE, Budgie, LXQt,
//  Ubuntu's GNOME, and plain GNOME with the AppIndicator extension.
//

#ifndef TELEPHONE_TRAY_H
#define TELEPHONE_TRAY_H

#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    TTRAY_ITEM_SHOW = 1,
    TTRAY_ITEM_STATUS = 2,   // disabled label with the registration status
    TTRAY_ITEM_ONLINE = 3,   // "Go Offline" / "Go Online"
    TTRAY_ITEM_AUTOSTART = 4,// checkmark: start at login
    TTRAY_ITEM_QUIT = 5,
    TTRAY_ACTIVATE = 100,    // left click on the icon
} ttray_event;

typedef void (*ttray_callback)(int event, void *user_data);
// Called when a tray host appears (true) or disappears (false).
typedef void (*ttray_host_callback)(bool available, void *user_data);

typedef struct {
    const char *id;            // e.g. "com.tlphn.Telephone"
    const char *title;         // e.g. "Telephone"
    const char *icon_name;     // themed icon name
    const char *icon_theme_path; // directory with hicolor/..., may be NULL
    const char *icon_file;     // image file used for IconPixmap (hosts that ignore theme paths), may be NULL
    ttray_callback on_event;
    ttray_host_callback on_host;
    void *user_data;
} ttray_config;

// Starts exporting the item on the session bus. Returns false if there's no session bus.
bool ttray_start(const ttray_config *config);
// Whether a StatusNotifierWatcher with a host has accepted the item.
bool ttray_is_available(void);
// Updates the status line, tooltip and the online/offline and autostart items.
void ttray_set_state(const char *status, bool online_item_visible, bool online, bool autostart);
void ttray_stop(void);

#ifdef __cplusplus
}
#endif

#endif
