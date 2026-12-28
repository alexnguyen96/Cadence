"""Draws Cadence's icon for every platform: two sound waves, black where they meet.

    python3 tool/icon.py [preview.png]

Needs Pillow. With an argument it also saves a sheet to look at.
"""
import os
import sys

from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BLACK, WHITE = '#000000', '#FFFFFF'

# The highs and lows of both waves, from left to right, on a square of 1. They
# go on beyond it, for platforms that cut the shape out of a larger picture, and
# cross on its left and right edge.
FIRST = [(-.22, .6612), (.21, .40), (.66, .70), (1.12, .4314)]
SECOND = [(-.24, .40), (.25, .66), (.74, .27), (1.24, .66)]

# Both waves, the first alone, the second alone, and what is behind them.
LIGHT = (BLACK, '#6E6E6E', '#C4C4C4', WHITE)
DARK = (WHITE, '#969696', '#4E4E4E', '#111111')
TINTED = (*DARK[:3], BLACK)


def height(wave, x):
    """How far down a wave is. It is level at every high and low."""
    for (x0, y0), (x1, y1) in zip(wave, wave[1:]):
        if x <= x1:
            break
    t = min(max((x - x0) / (x1 - x0), 0), 1)
    return y0 + (y1 - y0) * t * t * (3 - 2 * t)


def draw(tones, size, scale=1.0):
    """A square picture, drawn large and made smaller for soft edges."""
    n = 2048
    both, first, second, ground = tones
    big = Image.new('RGB', (n, n), ground)
    pen = ImageDraw.Draw(big)

    def at(v):
        return (.5 + (v - .5) * scale) * n

    for i in range(n):
        x = .5 + ((i + .5) / n - .5) / scale
        a, b = at(height(FIRST, x)), at(height(SECOND, x))
        pen.line([i, min(a, b), i, max(a, b)], fill=first if a < b else second)
        pen.line([i, max(a, b), i, n], fill=both)
    return big.resize((size, size), Image.LANCZOS).convert('RGBA')


def rounded(image, inset, radius):
    """The shape macOS and older Android versions expect from the app itself."""
    n = image.width
    mask = Image.new('L', (n * 4, n * 4), 0)
    edge = n * 4 * inset
    ImageDraw.Draw(mask).rounded_rectangle(
        [edge, edge, n * 4 - edge, n * 4 - edge], n * 4 * radius, fill=255)
    out = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    out.paste(image, (0, 0), mask.resize((n, n), Image.LANCZOS))
    return out


def curve(wave, x0, x1):
    """A stretch of a wave as Bézier curves, for a path that is at its start."""
    out = []
    for (a, ya), (b, yb) in zip(wave, wave[1:]):
        t0, t1 = (max(x0, a) - a) / (b - a), (min(x1, b) - a) / (b - a)
        if t0 >= t1:
            continue
        points = [(a, ya), (a + (b - a) / 3, ya), (b - (b - a) / 3, yb), (b, yb)]

        def blossom(u, v, w):
            q = points
            for t in (u, v, w):
                q = [(p[0] + (r[0] - p[0]) * t, p[1] + (r[1] - p[1]) * t)
                     for p, r in zip(q, q[1:])]
            return q[0]

        out.append('C' + ' '.join(f'{x * 1024:.1f},{y * 1024:.1f}' for x, y in (
            blossom(t0, t0, t1), blossom(t0, t1, t1), blossom(t1, t1, t1))))
    return ''.join(out)


def vector(tones, scale, dp, whole=True):
    """An Android drawable. The waves fill its canvas, or stand alone in a
    square with round corners below when it is not [whole]. A tone is a colour,
    or how much shows of white."""
    x0, x1 = (-.24, 1.12) if whole else (0, 1)
    end, r = (1300, 0) if whole else (900, 200)

    def cross():
        """Where the lower of the two changes, by halving."""
        a, b = .3, .6
        for _ in range(40):
            m = (a + b) / 2
            if height(FIRST, m) < height(SECOND, m):
                a = m
            else:
                b = m
        return a

    def path(*parts):
        top = parts[0]
        d = f'M{top[1] * 1024:.1f},{height(top[0], top[1]) * 1024:.1f}'
        d += ''.join(curve(*part) for part in parts)
        d += f'V{end - r}'
        if r:
            d += f'a{r},{r} 0 0 1 -{r},{r}'
        d += f'H{parts[0][1] * 1024 + r:.1f}'
        if r:
            d += f'a{r},{r} 0 0 1 -{r},-{r}'
        return d + 'Z'

    c = cross()
    both, first, second = tones[:3]
    below = [(SECOND, 0, c), (FIRST, c, 1)]
    if whole:
        below = [(FIRST, x0, 0), *below, (SECOND, 1, x1)]
    out = ['<vector xmlns:android="http://schemas.android.com/apk/res/android"',
           f'    android:width="{dp}dp" android:height="{dp}dp"',
           '    android:viewportWidth="1024" android:viewportHeight="1024">',
           '    <group android:pivotX="512" android:pivotY="512"'
           f' android:scaleX="{scale}" android:scaleY="{scale}"'
           # In the middle of the canvas when it stands alone.
           + ('>' if whole else ' android:translateY="-70">')]
    for tone, d in ((first, path((FIRST, x0, x1))), (second, path((SECOND, x0, x1))),
                    (both, path(*below))):
        fill = (f'android:fillColor="{tone}"' if isinstance(tone, str) else
                f'android:fillColor="{WHITE}" android:fillAlpha="{tone}"')
        out.append(f'        <path android:pathData="{d}" {fill} />')
    return '\n'.join(out + ['    </group>', '</vector>', ''])


def put(path, image):
    path = f'{ROOT}/{path}'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    image.save(path, optimize=True)


def write(path, text):
    path = f'{ROOT}/{path}'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8') as file:
        file.write(text)


def main():
    # iOS picks one for its light, dark and tinted home screens.
    ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    for name, tones in (('light', LIGHT), ('dark', DARK), ('tinted', TINTED)):
        put(f'{ios}/{name}.png', draw(tones, 1024).convert('RGB'))

    mac = rounded(draw(LIGHT, 1024, 824 / 1024), 100 / 1024, 185 / 1024)
    for size in (16, 32, 64, 128, 256, 512, 1024):
        put(f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png',
            mac.resize((size, size), Image.LANCZOS))

    # Launchers show the middle two thirds, and tint the last one themselves.
    res = 'android/app/src/main/res'
    write(f'{res}/drawable/ic_launcher_foreground.xml', vector(LIGHT, .667, 108))
    write(f'{res}/drawable/ic_launcher_monochrome.xml', vector((1, .55, .28), .667, 108))
    write(f'{res}/drawable/ic_notification.xml', vector((1, .6, .35), .92, 24, whole=False))
    write(f'{res}/mipmap-anydpi-v26/ic_launcher.xml',
          '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <background android:drawable="@android:color/white" />\n'
          '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
          '    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />\n'
          '</adaptive-icon>\n')
    for name, size in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        put(f'{res}/mipmap-{name}/ic_launcher.png',
            rounded(draw(LIGHT, size * 4, .92), .04, .2).resize((size, size), Image.LANCZOS))

    for size in (192, 512):
        put(f'web/icons/Icon-{size}.png', rounded(draw(LIGHT, size), 0, .22))
        put(f'web/icons/Icon-maskable-{size}.png', draw(LIGHT, size, .9).convert('RGB'))
    # Seen on light and dark tabs.
    put('web/favicon.png', rounded(draw(LIGHT, 64), 0, .2))

    if len(sys.argv) > 1:
        sheet = Image.new('RGB', (1000, 260), '#8899AA')
        for i, tones in enumerate((LIGHT, DARK)):
            icon = rounded(draw(tones, 200), 0, .22)
            sheet.paste(icon, (30 + i * 230, 30), icon)
        sheet.paste(mac.resize((220, 220)), (490, 20), mac.resize((220, 220)))
        for i, size in enumerate((64, 32, 16)):
            icon = mac.resize((size, size), Image.LANCZOS)
            sheet.paste(icon, (730 + i * 80, 40), icon)
        sheet.save(sys.argv[1])


if __name__ == '__main__':
    main()
