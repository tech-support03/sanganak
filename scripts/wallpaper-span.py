#!/usr/bin/env python3
"""wallpaper-span — one image across every screen, cut along niri's layout.

    wallpaper-span IMAGE    print "OUTPUT<TAB>PIECE" for each screen

Off by default: `wallpaper span on|off|toggle` writes ~/.config/rice/wallpaper-span,
and while it isn't "on" — or there is only one screen — this prints nothing and
wallpaper-init / wallpaper-next give every screen the whole image, as before.

The image is scaled to cover the box around all the outputs (their logical
positions from `niri msg --json outputs`), centred, and each output gets its
own crop at its pixel size in ~/.cache/wallpaper-span/ — what
`swaybg -o OUTPUT -i PIECE -m fill` and `awww img -o OUTPUT PIECE` draw edge to
edge. Crops are reused while the image and the layout are unchanged. Needs
ImageMagick (`magick`, which pywal depends on); on any failure it prints
nothing, so the callers fall back to one image per screen.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys

HOME = os.path.expanduser('~')
STATE = os.path.join(HOME, '.config/rice/wallpaper-span')
CACHE = os.path.join(HOME, '.cache/wallpaper-span')


def enabled():
    try:
        with open(STATE) as f:
            return f.read().strip() == 'on'
    except OSError:
        return False


def outputs():
    """[(name, x, y, w, h, scale)] for the enabled outputs, in logical pixels."""
    raw = subprocess.run(['niri', 'msg', '--json', 'outputs'], capture_output=True,
                         text=True, check=True, timeout=5).stdout
    outs = []
    for name, o in json.loads(raw).items():
        lg = o.get('logical')
        if lg:
            outs.append((name, lg['x'], lg['y'], lg['width'], lg['height'], lg['scale']))
    return sorted(outs)


def image_size(path):
    out = subprocess.run(['magick', path + '[0]', '-auto-orient', '-format', '%w %h', 'info:'],
                         capture_output=True, text=True, check=True, timeout=30).stdout
    w, h = out.split()
    return int(w), int(h)


def main(argv):
    if len(argv) != 2 or argv[1].startswith('-'):
        sys.exit(__doc__)
    img = os.path.realpath(argv[1])
    if not enabled() or not shutil.which('magick') or not shutil.which('niri'):
        return
    outs = outputs()
    if len(outs) < 2:
        return

    st = os.stat(img)
    key = hashlib.sha1(repr((img, st.st_mtime_ns, st.st_size, outs)).encode()).hexdigest()[:10]
    pieces = [(o[0], os.path.join(CACHE, f'{o[0]}-{key}.jpg')) for o in outs]
    os.makedirs(CACHE, exist_ok=True)

    if not all(os.path.exists(p) for _, p in pieces):
        iw, ih = image_size(img)
        x0 = min(o[1] for o in outs)
        y0 = min(o[2] for o in outs)
        bw = max(o[1] + o[3] for o in outs) - x0
        bh = max(o[2] + o[4] for o in outs) - y0
        s = max(bw / iw, bh / ih)                   # logical px per image px: cover the box
        ox, oy = (iw * s - bw) / 2, (ih * s - bh) / 2
        jobs = []
        for (name, x, y, w, h, k), (_, piece) in zip(outs, pieces):
            rw, rh = round(iw * s * k), round(ih * s * k)
            pw, ph = round(w * k), round(h * k)
            cx = min(round((x - x0 + ox) * k), rw - pw)
            cy = min(round((y - y0 + oy) * k), rh - ph)
            jobs.append(subprocess.Popen(
                ['magick', img + '[0]', '-auto-orient', '-resize', f'{rw}x{rh}!',
                 '-crop', f'{pw}x{ph}+{cx}+{cy}', '+repage', '-quality', '94', 'jpg:' + piece + '.part']))
        if any(j.wait(timeout=60) for j in jobs):
            sys.exit('wallpaper-span: magick failed')
        for _, piece in pieces:
            os.replace(piece + '.part', piece)

    keep = {os.path.basename(p) for _, p in pieces}
    for f in os.listdir(CACHE):
        if f not in keep:
            os.remove(os.path.join(CACHE, f))
    for name, piece in pieces:
        print(f'{name}\t{piece}')


if __name__ == '__main__':
    try:
        main(sys.argv)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as e:
        sys.exit(f'wallpaper-span: {e}')
