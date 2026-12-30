#!/usr/bin/env bash
# Build outside the repository as the wallpaper owner. The boot image contains
# this one public login wallpaper, never a link into a home directory.
set -euo pipefail
out=${1:?pass a fresh output directory}
wall=${2:-/var/cache/shell-greeter/current/wallpaper}
angular=/usr/share/plymouth/themes/angular
mkdir -p "$out"
test -r "$angular/angular.script"
test -f "$wall"
magick "$wall" -auto-orient -resize '2880x1800^' -gravity center -extent 2880x1800 \
  -blur 0x5 -fill '#100d18' -colorize 25% -strip -depth 8 "PNG24:$out/background.png"
# Preconvert the console copy as the wallpaper owner, outside the login path.
magick "$out/background.png" -alpha opaque -depth 8 BGRA:- | gzip -n -1 > "$out/console.bgra.gz"
# Stock Angular frames are opaque RGB on black. Preserve the bright dots,
# rolling off alpha near black to avoid a rectangular matte.
for i in {0..29}; do
  magick "$angular/progress-$i.png" -resize 288x288 -alpha set -channel A \
    -fx 'max(r,max(g,b))' +channel -alpha disassociate -alpha on -strip "PNG32:$out/progress-$i.png"
done
cp "$angular/LICENSE" "$out/"
cat > "$out/odyssey.plymouth" <<'THEME'
[Plymouth Theme]
Name=Odyssey
Description=Angular by Aditya Shakya over the greeter wallpaper
ModuleName=script

[script]
ImageDir=/usr/share/plymouth/themes/odyssey
ScriptFile=/usr/share/plymouth/themes/odyssey/odyssey.script
THEME
# Use Angular's own timing, prompt and message handling. The wallpaper sits
# behind every animation and prompt, including on scaled HiDPI displays.
cat > "$out/odyssey.script" <<'SCRIPT'
wall = Image("background.png");
background = Sprite();
fun fit_wallpaper() {
    w = Window.GetWidth(0);
    h = Window.GetHeight(0);
    if (!w || !h) return;
    scale = w / wall.GetWidth();
    if (h / wall.GetHeight() > scale)
        scale = h / wall.GetHeight();
    back = wall.Scale(Math.Int(wall.GetWidth()*scale), Math.Int(wall.GetHeight()*scale));
    background.SetImage(back);
    background.SetPosition(Window.GetX() + (w - back.GetWidth())/2, Window.GetY() + (h - back.GetHeight())/2, -10);
}
fit_wallpaper();
SCRIPT
cat "$angular/angular.script" >> "$out/odyssey.script"
cat >> "$out/odyssey.script" <<'SCRIPT'

// The firmware renderer can disappear before the native panel is added.
fun refit_display() {
    if (!Window.GetWidth(0) || !Window.GetHeight(0)) return;
    fit_wallpaper();
    screen.w = Window.GetWidth(0);
    screen.h = Window.GetHeight(0);
    screen.half.w = screen.w / 2;
    screen.half.h = screen.h / 2;
    flyingman_sprite.SetX(Window.GetX() + screen.half.w - flyingman_image[0].GetWidth()/2);
    flyingman_sprite.SetY(Window.GetY() + screen.half.h - flyingman_image[0].GetHeight()/2);
}
Plymouth.SetDisplayHotplugFunction(refit_display);

fun finish_splash() {
    flyingman_sprite.SetOpacity(0);
}
Plymouth.SetQuitFunction(finish_splash);
SCRIPT
grep -q 'flyingman_sprite.SetImage' "$out/odyssey.script"
