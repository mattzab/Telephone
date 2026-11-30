#!/usr/bin/env python3
"""A minimal StatusNotifierWatcher + host for tests, and a client to drive tray items.

  sni_watcher.py serve ITEMS_FILE      own org.kde.StatusNotifierWatcher, act as the host, and keep the
                                       registered items (bus name + path) in ITEMS_FILE, one per line
  sni_watcher.py props SERVICE         print the item's properties as JSON
  sni_watcher.py menu SERVICE          print the menu as JSON: [{id, label, enabled, visible, toggle-state}]
  sni_watcher.py click SERVICE LABEL   send a "clicked" event to the menu item whose label starts with LABEL
  sni_watcher.py activate SERVICE      left-click the icon (Activate)

SERVICE is a line from ITEMS_FILE ("busname/path" as Plasma and the AppIndicator extension accept it).
"""
import json, sys, time
from gi.repository import Gio, GLib

WATCHER_XML = """<node><interface name='org.kde.StatusNotifierWatcher'>
 <method name='RegisterStatusNotifierItem'><arg type='s' direction='in'/></method>
 <method name='RegisterStatusNotifierHost'><arg type='s' direction='in'/></method>
 <property name='RegisteredStatusNotifierItems' type='as' access='read'/>
 <property name='IsStatusNotifierHostRegistered' type='b' access='read'/>
 <property name='ProtocolVersion' type='i' access='read'/>
 <signal name='StatusNotifierItemRegistered'><arg type='s'/></signal>
 <signal name='StatusNotifierItemUnregistered'><arg type='s'/></signal>
 <signal name='StatusNotifierHostRegistered'/>
</interface></node>"""


def bus():
    return Gio.bus_get_sync(Gio.BusType.SESSION, None)


def split(service):
    name, _, path = service.partition("/")
    return name, "/" + path if path else "/StatusNotifierItem"


def serve(items_file):
    items = {}
    conn = bus()

    def save():
        with open(items_file, "w") as f:
            f.write("".join(s + "\n" for s in items.values()))

    def method(conn, sender, path, iface, name, params, inv):
        if name == "RegisterStatusNotifierItem":
            arg = params.unpack()[0]
            service = f"{sender}{arg}" if arg.startswith("/") else f"{arg}/StatusNotifierItem"
            items[sender] = service
            save()
            conn.emit_signal(None, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                             "StatusNotifierItemRegistered", GLib.Variant("(s)", (service,)))
            print("registered", service, flush=True)
        inv.return_value(None)

    def get_property(conn, sender, path, iface, name):
        if name == "RegisteredStatusNotifierItems":
            return GLib.Variant("as", list(items.values()))
        if name == "IsStatusNotifierHostRegistered":
            return GLib.Variant("b", True)
        if name == "ProtocolVersion":
            return GLib.Variant("i", 0)

    def owner_changed(conn, sender, path, iface, signal, params):
        name, old, new = params.unpack()
        if not new and name in items:
            service = items.pop(name)
            save()
            print("unregistered", service, flush=True)

    node = Gio.DBusNodeInfo.new_for_xml(WATCHER_XML)
    conn.register_object("/StatusNotifierWatcher", node.interfaces[0], method, get_property, None)
    conn.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus", "NameOwnerChanged",
                          "/org/freedesktop/DBus", None, Gio.DBusSignalFlags.NONE, owner_changed)
    open(items_file, "w").close()
    Gio.bus_own_name_on_connection(conn, "org.kde.StatusNotifierWatcher", Gio.BusNameOwnerFlags.NONE,
                                   lambda *a: print("watcher ready", flush=True), None)
    GLib.MainLoop().run()


def call(service, path, iface, method, args, reply):
    name, _ = split(service)
    return bus().call_sync(name, path, iface, method, args, GLib.VariantType(reply) if reply else None,
                           Gio.DBusCallFlags.NONE, 5000, None)


def props(service):
    name, path = split(service)
    result = call(service, path, "org.freedesktop.DBus.Properties", "GetAll",
                  GLib.Variant("(s)", ("org.kde.StatusNotifierItem",)), "(a{sv})").unpack()[0]
    result["IconPixmap"] = [[w, h, len(data)] for w, h, data in result.get("IconPixmap", [])]
    print(json.dumps(result, default=str))


def menu_items(service):
    name, path = split(service)
    menu = call(service, path, "org.freedesktop.DBus.Properties", "Get",
                GLib.Variant("(ss)", ("org.kde.StatusNotifierItem", "Menu")), "(v)").unpack()[0]
    _, layout = call(service, menu, "com.canonical.dbusmenu", "GetLayout",
                     GLib.Variant("(iias)", (0, -1, [])), "(u(ia{sv}av))").unpack()
    out = []
    for child in layout[2]:
        cid, p, _ = child
        if p.get("type") == "separator":
            continue
        out.append({"id": cid, "label": p.get("label", ""), "enabled": p.get("enabled", True),
                    "visible": p.get("visible", True), "toggle-state": p.get("toggle-state")})
    return menu, out


def click(service, label):
    menu, items = menu_items(service)
    for item in items:
        if item["label"].startswith(label):
            call(service, menu, "com.canonical.dbusmenu", "Event",
                 GLib.Variant("(isvu)", (item["id"], "clicked", GLib.Variant("i", 0), int(time.time()))), None)
            return
    sys.exit(f"no menu item starting with {label!r}: {[i['label'] for i in items]}")


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "serve":
        serve(sys.argv[2])
    elif cmd == "props":
        props(sys.argv[2])
    elif cmd == "menu":
        print(json.dumps(menu_items(sys.argv[2])[1]))
    elif cmd == "click":
        click(sys.argv[2], sys.argv[3])
    elif cmd == "activate":
        name, path = split(sys.argv[2])
        call(sys.argv[2], path, "org.kde.StatusNotifierItem", "Activate", GLib.Variant("(ii)", (0, 0)), None)
    else:
        sys.exit(__doc__)
