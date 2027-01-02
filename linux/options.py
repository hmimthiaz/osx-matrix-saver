#!/usr/bin/env python3
"""The options of CodeRain, laid out like those of the Mac version."""
import colorsys
import json
import os
import subprocess
import sys
import threading
from pathlib import Path

try:
    import gi
    gi.require_version("Gdk", "4.0")
    gi.require_version("Gtk", "4.0")
    from gi.repository import Gdk, Gio, GLib, Gtk
except (ImportError, ValueError):
    sys.exit("coderain: The options need GTK 4. On Ubuntu: sudo apt install python3-gi gir1.2-gtk-4.0")

PROGRAM = str(Path(__file__).resolve().parent / "coderain")
SETTINGS = Path(GLib.get_user_config_dir()) / "coderain/settings.json"
COLOURS = [("Green", None, None), ("Cyan", 0.50, 0.9), ("Blue", 0.60, 0.8), ("Purple", 0.77, 0.7),
           ("Pink", 0.90, 0.7), ("Red", 0.0, 0.9), ("Amber", 0.09, 0.9), ("White", 0.38, 0.0)]
HOW_TO_UPDATE = "https://github.com/hmimthiaz/osx-matrix-saver#linux"
WIDTH, HEIGHT = 440, 220   # of the preview

CSS = """
.swatch { min-width: 22px; min-height: 22px; padding: 0; border-radius: 99px; border: none; box-shadow: 0 0 0 1px alpha(currentColor, 0.2); }
.swatch.chosen { box-shadow: 0 0 0 3px alpha(currentColor, 0.9); }
.new { min-width: 7px; min-height: 7px; border-radius: 99px; background: #30d158; }
.preview { border-radius: 8px; background: black; }
"""


class Preview(Gtk.Picture):
    """CodeRain itself, drawing into this window."""

    def __init__(self, scale):
        super().__init__(overflow=Gtk.Overflow.HIDDEN)
        self.set_size_request(WIDTH, HEIGHT)
        self.add_css_class("preview")
        if hasattr(self, "set_content_fit"):   # new in GTK 4.8
            self.set_content_fit(Gtk.ContentFit.FILL)
        self.size = (WIDTH * scale, HEIGHT * scale)
        self.process = subprocess.Popen([PROGRAM, "--preview", *map(str, self.size), str(scale)], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        self.is_busy = False
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        count = self.size[0] * self.size[1] * 3
        while len(frame := self.process.stdout.read(count)) == count:
            if not self.is_busy:   # a slow window skips frames
                self.is_busy = True
                GLib.idle_add(self.show_frame, frame)

    def show_frame(self, frame):
        self.set_paintable(Gdk.MemoryTexture.new(*self.size, Gdk.MemoryFormat.R8G8B8, GLib.Bytes.new(frame), self.size[0] * 3))
        self.is_busy = False

    def change(self, settings):
        try:
            self.process.stdin.write((json.dumps(settings) + "\n").encode())
            self.process.stdin.flush()
        except OSError:
            pass   # the options still work without a preview

    def close(self):
        self.process.kill()
        self.process.wait()


class Options(Gtk.ApplicationWindow):
    def __init__(self, app, known):
        super().__init__(application=app, title="CodeRain Options", resizable=False)
        self.known = known
        self.settings = dict(known["current"])
        self.is_filling = False
        self.new_version = ""
        self.sliders = {}

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14, margin_top=20, margin_bottom=6, margin_start=20, margin_end=20)
        monitors = list(Gdk.Display.get_default().get_monitors())
        # On a low screen the options scroll, so that the buttons below them stay in view.
        room = min(monitor.get_geometry().height for monitor in monitors) - 260
        self.set_child(Gtk.Box(orientation=Gtk.Orientation.VERTICAL))
        self.get_child().append(Gtk.ScrolledWindow(child=box, hscrollbar_policy=Gtk.PolicyType.NEVER, propagate_natural_height=True,
                                                   max_content_height=max(room, 200)))
        scale = max(monitor.get_scale_factor() for monitor in monitors)
        self.preview = Preview(scale)
        box.append(self.preview)
        box.append(self.slider("Character size", "cellWidth", "Small", "Large"))
        box.append(self.slider("Camera speed", "flySpeed", "Still", "Fast"))
        box.append(self.slider("Rain speed", "rainSpeed", "Slow", "Fast"))
        box.append(self.colours())
        box.append(self.slider("Hue", "hue", "", ""))
        box.append(self.slider("Colour strength", "saturation", "White", "Full"))
        box.append(self.surprises())
        self.greets = Gtk.CheckButton(label="Greet me by name", tooltip_text="Some typed messages use your first name, which people nearby can see")
        self.greets.connect("toggled", lambda button: self.set_value("greetsByName", button.get_active()))
        box.append(self.row("", self.greets))
        self.announces = Gtk.CheckButton(label="Tell me about new versions", tooltip_text="Checks GitHub at most once a day. Nothing is downloaded or installed")
        self.announces.connect("toggled", lambda button: self.set_value("announcesUpdates", button.get_active()))
        box.append(self.row("", self.announces))
        box.append(self.start())
        below = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=14, margin_top=8, margin_bottom=20, margin_start=20, margin_end=20)
        for part in (self.buttons(), Gtk.Separator(), self.update_note(), self.credits()):
            below.append(part)
        self.get_child().append(below)

        keys = Gtk.EventControllerKey()
        keys.connect("key-pressed", lambda _, key, *rest: key == Gdk.KEY_Escape and (self.close() or True))
        self.add_controller(keys)
        self.connect("close-request", lambda _: self.preview.close())
        self.fill()
        if self.settings["announcesUpdates"]:
            threading.Thread(target=self.look_for_update, daemon=True).start()

    def look_for_update(self):
        try:
            found = subprocess.run([PROGRAM, "--updates"], check=True, capture_output=True, text=True, timeout=30).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return   # the options still work without it
        GLib.idle_add(self.show_update, found)

    def show_update(self, version):
        self.new_version = version
        self.show_state()

    @staticmethod
    def row(title, *parts):
        row = Gtk.Box(spacing=10)
        row.append(Gtk.Label(label=title, width_request=110, xalign=1))
        for part in parts:
            row.append(part)
        return row

    @staticmethod
    def small(text, xalign):
        label = Gtk.Label(label=text, width_request=40, xalign=xalign)
        label.add_css_class("caption")
        label.add_css_class("dim-label")
        return label

    def slider(self, title, key, low, high):
        start, end = self.known["ranges"][key]
        slider = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, start, end, (end - start) / 100)
        slider.set_hexpand(True)
        slider.set_round_digits(-1)
        slider.update_property([Gtk.AccessibleProperty.LABEL], [title])
        slider.connect("value-changed", lambda it: self.set_value(key, it.get_value()))
        self.sliders[key] = slider
        return self.row(title, self.small(low, 1), slider, self.small(high, 0))

    def colours(self):
        self.swatches, parts, rules = [], [], []
        standard = self.known["standard"]
        for i, (name, hue, saturation) in enumerate(COLOURS):
            if hue is None:
                hue, saturation = standard["hue"], standard["saturation"]
            red, green, blue = (round(255 * part) for part in colorsys.hsv_to_rgb(hue, saturation, 1))
            rules.append(f".swatch.colour{i} {{ background: rgb({red}, {green}, {blue}); }}")
            swatch = Gtk.Button(tooltip_text=name, valign=Gtk.Align.CENTER)
            swatch.add_css_class("swatch")
            swatch.add_css_class(f"colour{i}")
            swatch.update_property([Gtk.AccessibleProperty.LABEL], [name])
            swatch.connect("clicked", lambda _, hue=hue, saturation=saturation: self.choose_colour(hue, saturation))
            self.swatches.append((swatch, hue, saturation))
            parts.append(swatch)
        style = Gtk.CssProvider()
        style.load_from_data((CSS + "\n".join(rules)).encode())
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        return self.row("Colour", *parts)

    def surprises(self):
        group = Gtk.Box(hexpand=True, homogeneous=True, tooltip_text="Exploding boxes and golden balls, typed messages and the time")
        group.add_css_class("linked")
        self.choices = {}
        for choice in self.known["surprises"]:
            button = Gtk.ToggleButton(label=choice.capitalize(), group=next(iter(self.choices.values()), None))
            button.connect("toggled", lambda it, choice=choice: it.get_active() and self.set_value("surprises", choice))
            self.choices[choice] = button
            group.append(button)
        return self.row("Surprises", group)

    def start(self):
        low, high = self.known["ranges"]["wait"]
        self.starts = Gtk.CheckButton(label="After", active=self.known["startsByItself"])
        self.wait = Gtk.SpinButton.new_with_range(low, high, 1)
        self.wait.connect("value-changed", lambda it: self.set_value("wait", it.get_value()))
        self.starts.connect("toggled", lambda _: self.show_state())
        self.note = Gtk.Label(xalign=0, wrap=True, max_width_chars=1, hexpand=True, margin_start=120)
        self.note.add_css_class("caption")
        self.note.add_css_class("dim-label")
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=6)
        box.append(self.row("Start by itself", self.starts, self.wait, Gtk.Label(label="minutes without input")))
        box.append(self.note)
        return box

    def buttons(self):
        restore, cancel, ok = Gtk.Button(label="Restore Defaults"), Gtk.Button(label="Cancel"), Gtk.Button(label="OK")
        restore.connect("clicked", lambda _: self.restore())
        cancel.connect("clicked", lambda _: self.close())
        ok.connect("clicked", lambda _: self.save())
        ok.add_css_class("suggested-action")
        self.set_default_widget(ok)
        row = Gtk.Box(spacing=10, margin_top=6)
        row.append(restore)
        row.append(Gtk.Box(hexpand=True))
        row.append(cancel)
        row.append(ok)
        return row

    def update_note(self):
        dot = Gtk.Box(valign=Gtk.Align.CENTER)
        dot.add_css_class("new")
        self.update_text = Gtk.Label(xalign=0, hexpand=True)
        self.update = Gtk.Box(spacing=6)
        for part in (dot, self.update_text, Gtk.Label(label=f'<a href="{HOW_TO_UPDATE}">How to update</a>', use_markup=True)):
            self.update.append(part)
        return self.update

    def credits(self):
        row = Gtk.CenterBox()
        maker = Gtk.Label(label=f'CodeRain {self.known["version"]} by <a href="https://www.imthi.com/">Imthiaz Rafiq</a>', use_markup=True)
        code = Gtk.Label(label='<a href="https://github.com/hmimthiaz/osx-matrix-saver">View on GitHub</a>', use_markup=True)
        for label in (maker, code):
            label.add_css_class("caption")
        row.set_start_widget(maker)
        row.set_end_widget(code)
        return row

    def set_value(self, key, value):
        if self.is_filling:
            return
        self.settings[key] = value
        self.preview.change(self.settings)
        self.show_state()

    def choose_colour(self, hue, saturation):
        self.settings.update(hue=hue, saturation=saturation)
        self.fill()

    def restore(self):
        self.settings = dict(self.known["standard"])
        self.fill()

    def fill(self):
        """Shows the settings in the controls."""
        self.is_filling = True
        for key, slider in self.sliders.items():
            slider.set_value(self.settings[key])
        self.choices[self.settings["surprises"]].set_active(True)
        self.greets.set_active(self.settings["greetsByName"])
        self.announces.set_active(self.settings["announcesUpdates"])
        self.wait.set_value(self.settings["wait"])
        self.is_filling = False
        self.preview.change(self.settings)
        self.show_state()

    def show_state(self):
        for swatch, hue, saturation in self.swatches:
            is_chosen = (self.settings["hue"], self.settings["saturation"]) == (hue, saturation)
            (swatch.add_css_class if is_chosen else swatch.remove_css_class)("chosen")
        self.greets.set_sensitive(self.settings["surprises"] != "off")
        self.update_text.set_label(f"Version {self.new_version} is available")
        self.update.set_visible(bool(self.new_version) and self.settings["announcesUpdates"])
        can_start = self.known["canStartByItself"]
        self.starts.set_sensitive(can_start)
        self.wait.set_sensitive(can_start and self.starts.get_active())
        blank = self.blank_minutes()
        note = ""
        if not can_start:
            note = "This only works on the GNOME desktop so far."
        elif self.starts.get_active() and blank and self.settings["wait"] >= blank:
            note = f"Your screen turns off after {blank:g} min, so you would not see the rain. Choose less, or change it in Settings."
        self.note.set_label(note)
        self.note.set_visible(bool(note))

    @staticmethod
    def blank_minutes():
        """When the desktop turns the screen off, or 0 if it does not or does not say."""
        name = "org.gnome.desktop.session"
        source = Gio.SettingsSchemaSource.get_default()
        return Gio.Settings.new(name).get_uint("idle-delay") / 60 if source and source.lookup(name, True) else 0

    def save(self):
        problem = "The options could not be saved"
        try:
            SETTINGS.parent.mkdir(parents=True, exist_ok=True)
            new = SETTINGS.with_suffix(".new")
            new.write_text(json.dumps(self.settings, indent=2) + "\n")
            os.replace(new, SETTINGS)
            if self.starts.get_active() != self.known["startsByItself"]:
                problem = "The other options are saved, but \"Start by itself\" could not be changed"
                subprocess.run([PROGRAM, "--on" if self.starts.get_active() else "--off"], check=True, capture_output=True, text=True, timeout=30)
        except (OSError, subprocess.SubprocessError) as error:
            reason = (getattr(error, "stderr", None) or str(error)).strip()
            # Gtk.AlertDialog is newer than the GTK of Raspberry Pi OS.
            message = Gtk.MessageDialog(transient_for=self, modal=True, buttons=Gtk.ButtonsType.CLOSE, text=problem,
                                        secondary_text=reason)
            message.connect("response", lambda it, _: it.destroy())
            message.present()
            return
        self.close()


def main():
    known = json.loads(subprocess.run([PROGRAM, "--settings"], check=True, capture_output=True, timeout=10).stdout)
    app = Gtk.Application(application_id="io.github.hmimthiaz.CodeRain.Options")
    app.connect("activate", lambda _: (app.get_active_window() or Options(app, known)).present())
    return app.run()


if __name__ == "__main__":
    sys.exit(main())
