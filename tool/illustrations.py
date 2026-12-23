"""Draws Cadence's line illustrations and app icon.

    python3 tool/illustrations.py [preview.png]

Writes assets/art/*.svg and the icons of every platform, which needs Pillow. With
an argument it also renders a contact sheet. The drawings are original to this project.
"""
import math, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# The app swaps these four for the current theme (see lib/ui/common/art.dart).
INK, PAPER, TINT, RED = '#24242A', '#FFFFFF', '#E6E6EA', '#A4473C'


class Art:
    def __init__(self, w, h):
        self.w, self.h, self.items = w, h, []

    def path(self, d, fill=None, stroke=INK, width=1.8):
        self.items.append((d, fill, stroke, width))
        return self

    def line(self, d, width=1.8, stroke=INK):
        return self.path(d, None, stroke, width)

    def oval(self, x, y, rx, ry=None, **kw):
        ry = ry or rx
        k = 0.5523
        a, b = rx * k, ry * k
        return self.path(
            f'M{x-rx} {y}C{x-rx} {y-b} {x-a} {y-ry} {x} {y-ry}'
            f'C{x+a} {y-ry} {x+rx} {y-b} {x+rx} {y}'
            f'C{x+rx} {y+b} {x+a} {y+ry} {x} {y+ry}'
            f'C{x-a} {y+ry} {x-rx} {y+b} {x-rx} {y}Z', **kw)

    def rings(self, *spots):
        for x, y, r in spots:
            self.oval(x, y, r, stroke='#C9C9CF', width=1.2)
        return self

    def leaf(self, x, y, angle, length, fill=PAPER, belly=0.26):
        """A pointed leaf growing from (x, y); 0 degrees is straight up."""
        a = math.radians(angle)
        def p(along, across):
            return (round(x + math.sin(a) * along + math.cos(a) * across, 1),
                    round(y - math.cos(a) * along + math.sin(a) * across, 1))
        t, l1, l2 = p(length, 0), p(length*.3, -length*belly), p(length*.8, -length*belly*.8)
        r1, r2 = p(length*.8, length*belly*.8), p(length*.3, length*belly)
        m = p(length*.72, 0)
        f = lambda q: f'{q[0]} {q[1]}'
        self.path(f'M{x} {y}C{f(l1)} {f(l2)} {f(t)}C{f(r1)} {f(r2)} {x} {y}Z', fill, INK, 1.6)
        return self.line(f'M{x} {y}L{f(m)}', 1.2, INK if fill != INK else PAPER)

    def svg(self):
        out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {self.w} {self.h}">']
        for d, fill, stroke, width in self.items:
            pen = f' stroke="{stroke}" stroke-width="{width}" stroke-linecap="round" stroke-linejoin="round"' if stroke else ''
            out.append(f'<path d="{d}" fill="{fill or "none"}"{pen}/>')
        return '\n'.join(out + ['</svg>\n'])

    def polylines(self, d):
        t = re.findall(r'[MLCZ]|-?\d+\.?\d*', d)
        i, cmd, pts, out, closed = 0, None, [], [], False
        while i < len(t):
            if t[i] in 'MLCZ':
                cmd = t[i]; i += 1
                if cmd == 'Z':
                    out.append((pts, True)); pts = []
                continue
            n = {'M': 2, 'L': 2, 'C': 6}[cmd]
            v = [float(x) for x in t[i:i+n]]; i += n
            if cmd == 'M':
                if pts: out.append((pts, False))
                pts = [(v[0], v[1])]; cmd = 'L'
            elif cmd == 'L':
                pts.append((v[0], v[1]))
            else:
                x0, y0 = pts[-1]
                for s in range(1, 25):
                    u = s / 24; w = 1 - u
                    pts.append(tuple(w**3*a + 3*w*w*u*b + 3*w*u*u*c + u**3*e
                               for a, b, c, e in ((x0, v[0], v[2], v[4]), (y0, v[1], v[3], v[5]))))
        if pts: out.append((pts, False))
        return out

    def draw(self, draw, scale, dx=0, dy=0):
        for d, fill, stroke, width in self.items:
            for pts, closed in self.polylines(d):
                q = [((x + dx) * scale, (y + dy) * scale) for x, y in pts]
                if fill and len(q) > 2: draw.polygon(q, fill=fill)
                if stroke:
                    if closed: q = q + [q[0]]
                    w = width * scale
                    draw.line(q, fill=stroke, width=max(1, round(w)))
                    for x, y in q:
                        draw.ellipse([x-w/2, y-w/2, x+w/2, y+w/2], fill=stroke)


def person_with_laptop():
    a = Art(320, 230)
    a.rings((62, 60, 6), (250, 34, 5), (276, 84, 9), (100, 28, 3.5), (228, 92, 3))
    a.line('M36 204L286 204', 2)
    for angle, n in ((-48, 44), (-20, 60), (12, 48)): a.leaf(66, 204, angle, n)
    for angle, n in ((-14, 40), (18, 62), (46, 46)): a.leaf(258, 204, angle, n)
    # Legs, crossed under the laptop.
    a.path('M112 203C96 200 98 182 114 176C134 168 150 166 166 166C184 166 204 168 220 177C234 184 234 201 218 203Z', INK)
    a.path('M106 203C100 194 110 188 122 192L136 203Z', PAPER)
    a.path('M226 203C231 194 221 188 209 192L196 203Z', PAPER)
    # Jumper.
    a.path('M136 178C130 150 128 124 142 112C150 105 184 105 192 112C206 124 204 152 198 178Z', TINT)
    a.line('M154 107C158 115 176 115 180 107')
    # Neck and head.
    a.path('M159 108L159 94L175 94L175 108C172 113 162 113 159 108Z', PAPER)
    a.path('M149 76C147 58 158 50 168 50C181 50 188 60 186 76C185 90 178 98 168 98C157 98 150 90 149 76Z', PAPER)
    a.path('M146 74C138 50 152 36 168 38C178 30 200 42 190 74C187 70 187 66 186 62C176 66 164 62 160 58C156 62 151 66 149 76Z', INK)
    a.line('M160 77C161 79 163 79 164 77M173 77C174 79 176 79 177 77', 1.6)
    a.line('M168 79L166 84L169 85', 1.3)
    a.line('M163 90C166 93 171 93 174 89', 1.6)
    # Arms round the screen.
    a.path('M140 116C122 126 112 146 112 164C112 172 122 174 128 170L138 160', TINT)
    a.path('M194 116C212 126 224 146 224 164C224 172 214 174 208 170L198 160', TINT)
    # Laptop seen from behind.
    a.path('M124 146C124 143 126 141 129 141L207 141C210 141 212 143 212 146L217 190C217 193 215 195 212 195L124 195C121 195 119 193 119 190Z', PAPER, INK, 2)
    a.path('M106 195L230 195L226 203L110 203Z', PAPER, INK, 2)
    a.oval(168, 167, 11)
    a.line('M163 167L167 171L174 163', 2, RED)
    a.path('M114 168C110 164 112 158 118 160L125 164L124 174Z', PAPER)
    a.path('M222 168C226 164 224 158 218 160L212 164L213 174Z', PAPER)
    return a


def person_at_desk():
    a = Art(320, 230)
    a.rings((44, 78, 5), (280, 40, 8), (108, 26, 4), (292, 118, 4), (70, 128, 3))
    a.line('M30 210L292 210', 2)
    # Desk.
    a.path('M118 146L286 146L286 153L118 153Z', PAPER, INK, 2)
    a.line('M142 153L132 210M268 153L278 210', 2)
    # Screen on the desk.
    a.path('M206 78L272 78C275 78 277 80 277 83L277 124C277 127 275 129 272 129L206 129C203 129 201 127 201 124L201 83C201 80 203 78 206 78Z', PAPER, INK, 2)
    a.line('M213 92L240 92M213 102L262 102M213 112L250 112', 1.6, '#C9C9CF')
    a.line('M213 92L228 92', 2, RED)
    a.path('M232 129L230 146L248 146L246 129Z', TINT)
    # Mug.
    a.path('M176 130L192 130L190 146L178 146Z', PAPER)
    a.line('M192 133C199 133 199 141 191 141M181 125C179 121 184 119 182 115M187 125C185 121 190 119 188 115', 1.4)
    # Chair.
    a.path('M56 122C50 122 48 128 50 134L58 172L70 172L64 128C63 124 60 122 56 122Z', TINT)
    a.path('M58 172L122 172L122 180L60 180Z', INK)
    a.line('M90 180L90 200M70 210C74 202 84 200 90 200C96 200 106 202 110 210', 2)
    # Legs under the desk.
    a.path('M78 172C74 160 84 152 100 154L142 158C152 159 156 166 154 174L148 204L134 204L138 176L100 178Z', INK)
    a.path('M132 204L150 204C158 204 162 207 162 210L132 210Z', PAPER)
    # Hair behind the back.
    a.path('M84 46C62 50 58 76 62 98C64 114 56 124 64 134C76 144 92 134 94 116L100 60Z', INK)
    # Body.
    a.path('M76 170C70 142 74 112 90 104C100 99 114 102 119 110C127 124 126 150 122 172Z', PAPER)
    # Arm to the keyboard.
    a.path('M98 116C94 128 100 144 112 148C126 152 148 146 162 143L160 134C148 136 132 136 124 132L114 116C110 109 101 109 98 116Z', TINT)
    a.path('M161 134C168 131 174 134 173 139C172 144 166 145 162 143Z', PAPER)
    # Head.
    a.path('M96 104L97 90L112 92L112 105C108 111 100 110 96 104Z', PAPER)
    a.path('M88 66C88 50 98 44 108 45C121 46 126 56 125 70C124 86 117 95 107 95C96 95 88 84 88 66Z', PAPER)
    a.path('M84 80C74 54 86 34 106 36C122 36 130 48 127 60C118 62 108 58 104 52C104 64 98 70 94 72C94 80 92 84 90 90Z', INK)
    a.line('M111 71C112 73 114 73 115 71M120 71C121 73 122 73 123 71', 1.6)
    a.line('M119 73L121 79L118 80', 1.3)
    a.line('M111 85C114 87 117 87 119 85', 1.6)
    # Headphones.
    a.path('M86 62C92 60 96 64 96 71C96 78 92 82 87 80C83 78 82 64 86 62Z', RED)
    for angle, n in ((-34, 34), (-4, 46), (28, 36)): a.leaf(30, 210, angle, n)
    return a


def rocket():
    a = Art(320, 230)
    a.rings((58, 52, 7), (288, 92, 5), (92, 116, 4), (238, 132, 8), (214, 30, 3.5))
    a.line('M70 206L250 206', 2)
    for x, y, r in ((110, 199, 13), (132, 194, 17), (188, 194, 17), (212, 199, 13), (160, 196, 18)):
        a.oval(x, y, r, fill=TINT)
    a.path('M92 206L230 206L230 228L92 228Z', PAPER, None)
    a.line('M70 206L250 206', 2)
    a.path('M148 168L160 194L172 168Z', RED)
    a.path('M132 118C112 126 108 146 110 166L136 152Z', INK)
    a.path('M188 118C208 126 212 146 210 166L184 152Z', INK)
    a.path('M160 26C134 50 126 92 134 156L186 156C194 92 186 50 160 26Z', PAPER, INK, 2)
    a.path('M160 26C151 34 144 45 140 58C152 63 168 63 180 58C176 45 169 34 160 26Z', INK)
    a.oval(160, 92, 17, fill=TINT)
    a.oval(160, 92, 11, fill=PAPER)
    a.line('M155 92L159 96L166 88', 2, RED)
    a.path('M138 156L182 156L178 168L142 168Z', TINT)
    a.line('M133 134C150 140 170 140 187 134')
    a.line('M58 176L58 188M52 182L64 182M264 164L264 176M258 170L270 170M226 82L226 90M222 86L230 86', 1.4)
    a.path('M262 34C252 38 252 54 264 57C256 62 244 55 244 45C244 36 253 30 262 34Z', PAPER)
    return a


def garden():
    a = Art(320, 230)
    a.rings((72, 48, 6), (246, 40, 8), (112, 30, 3.5), (270, 104, 4), (54, 112, 4))
    a.line('M52 204L268 204', 2)
    def flower(x, y, r, base):
        a.line(f'M{x} {y}C{x+3} {y+40} {x-4} {(y+base)//2+20} {x} {base}', 2)
        for i in range(7):
            t = math.radians(i * 360 / 7 - 90)
            a.oval(round(x + math.cos(t) * r, 1), round(y + math.sin(t) * r, 1), r * .52, fill=PAPER)
        a.oval(x, y, r * .62, fill=TINT)
        a.oval(x, y, r * .22, fill=INK)
    a.leaf(118, 176, -62, 34).leaf(118, 188, 58, 30)
    flower(118, 110, 19, 204)
    a.leaf(206, 184, 60, 34, INK).leaf(206, 170, -58, 28)
    flower(206, 86, 22, 204)
    # A watering can between them.
    a.path('M146 164L184 164L188 204L142 204Z', PAPER, INK, 2)
    a.line('M150 164C150 144 180 144 180 164', 2)
    a.path('M143 192L122 170L127 166L145 178Z', TINT)
    a.path('M117 173L128 162', None, INK, 3)
    a.line('M158 184L163 189L173 178', 2, RED)
    for angle, n in ((-40, 24), (-8, 32), (26, 26)): a.leaf(74, 204, angle, n, INK)
    for angle, n in ((-26, 26), (8, 34), (40, 24)): a.leaf(248, 204, angle, n)
    return a


def mark(ground='#0D0D0F', tick='#F3F3F5', echoes=('#6C6C75', '#2B2B31'), single=False):
    """The app icon: a tick that runs off the tile, and its fading echoes.

    1024 px square, in the colors of the app's dark theme. The arms stand at 45
    degrees and an echo lies [step] further right and down, so it shows as a band
    along the long arm. For icons in a [single] color the echoes are translucent
    and must not lie on each other.
    """
    x, y, half, step, far = 446, 600, 80, 92, 1400
    e = half / math.sqrt(2)
    k = e * 0.5523

    def band(a, b):
        """What the tick covers on its way from [a] to [b] steps along."""
        def corner(n):
            u, v = x + n * step, y + n * step + e
            # The quarter circle at the bottom, from its left end to its right.
            r = (u - e, v), (u - e + k, v + k), (u + e - k, v + k), (u + e, v)
            return [f'{round(q, 1)} {round(w, 1)}' for q, w in r]
        p, q = corner(a), corner(b)
        end = lambda n: f'{round(x + n * step + e + far, 1)} {round(y + n * step + e - far, 1)}'
        return (f'M{p[0]}L{q[0]}C{q[1]} {q[2]} {q[3]}'
                f'L{end(b)}L{end(a)}L{p[3]}C{p[2]} {p[1]} {p[0]}Z')

    a = Art(1024, 1024)
    if ground:
        a.path('M0 0L1024 0L1024 1024L0 1024Z', ground, None)
    for n in range(len(echoes), 0, -1):
        a.path(band(n - 1 if single else 0, n), echoes[n - 1], None)
    return a.line(f'M286 440L{x} {y}L{x + far} {y - far}', 2 * half, tick)


def small_mark(ink):
    """The tick alone and whole, for places without a tile."""
    return Art(1024, 1024).line('M190 530L420 760L850 330', 150, ink)


ARTS = {'sitting': person_with_laptop, 'desk': person_at_desk, 'rocket': rocket, 'garden': garden}


def render(art, size, scale=1.0):
    """A square image of an icon, drawn large and made smaller for soft edges."""
    from PIL import Image, ImageDraw
    # The first shape is the ground if it covers everything.
    d, fill, *_ = art.items[0]
    big = Image.new('RGBA', (2048, 2048), fill if d.startswith('M0 0L') else (0, 0, 0, 0))
    gap = 1024 * (1 / scale - 1) / 2
    art.draw(ImageDraw.Draw(big), 2 * scale, gap, gap)
    return big.resize((size, size), Image.LANCZOS)


def rounded(image, inset, radius):
    """The shape macOS and older Android versions expect from the app itself."""
    from PIL import Image, ImageDraw
    n = image.width
    mask = Image.new('L', (n * 4, n * 4), 0)
    edge = n * 4 * inset
    ImageDraw.Draw(mask).rounded_rectangle(
        [edge, edge, n * 4 - edge, n * 4 - edge], n * 4 * radius, fill=255)
    out = Image.new('RGBA', (n, n), (0, 0, 0, 0))
    out.paste(image, (0, 0), mask.resize((n, n), Image.LANCZOS))
    return out


def vector(art, scale):
    """An Android drawable. Launchers cut the outer third of its canvas off."""
    out = ['<vector xmlns:android="http://schemas.android.com/apk/res/android"',
           '    android:width="108dp" android:height="108dp"',
           '    android:viewportWidth="1024" android:viewportHeight="1024">',
           f'    <group android:pivotX="512" android:pivotY="512" android:scaleX="{scale}" android:scaleY="{scale}">']
    for d, fill, stroke, width in art.items:
        pen = (f' android:strokeColor="{stroke}" android:strokeWidth="{width}"'
               ' android:strokeLineCap="round" android:strokeLineJoin="round"') if stroke else ''
        paint = f' android:fillColor="{fill}"' if fill else ''
        out.append(f'        <path android:pathData="{d}"{paint}{pen} />')
    return '\n'.join(out + ['    </group>', '</vector>', ''])


def icons():
    from PIL import Image

    def put(path, image):
        path = f'{ROOT}/{path}'
        os.makedirs(os.path.dirname(path), exist_ok=True)
        image.save(path, optimize=True)

    def write(path, text):
        path = f'{ROOT}/{path}'
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w') as f:
            f.write(text)

    tile = mark()
    # iOS picks one for its light, dark and tinted home screens.
    ios = 'ios/Runner/Assets.xcassets/AppIcon.appiconset'
    put(f'{ios}/light.png', render(tile, 1024).convert('RGB'))
    put(f'{ios}/dark.png', render(tile, 1024).convert('RGB'))
    # Pure greys: iOS colors the tinted one itself, and e-ink shows them best.
    plain = ('#000000', '#FFFFFF', ('#777777', '#333333'))
    put(f'{ios}/tinted.png', render(mark(*plain), 1024).convert('RGB'))

    for size in (16, 32, 64, 128, 256, 512, 1024):
        full = rounded(render(tile, 1024, 824 / 1024), 100 / 1024, 185 / 1024)
        put(f'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_{size}.png',
            full.resize((size, size), Image.LANCZOS))

    res = 'android/app/src/main/res'
    single = mark(None, '#000000', ('#80000000', '#40000000'), single=True)
    # Launchers show the middle 72 of the 108 dp.
    write(f'{res}/drawable/ic_launcher_foreground.xml', vector(mark(None, *plain[1:]), .667))
    write(f'{res}/drawable/ic_launcher_monochrome.xml', vector(single, .667))
    # Android shows only the outline of notification icons.
    write(f'{res}/drawable/ic_notice.xml', vector(small_mark('#000000'), 1).replace('108dp', '24dp'))
    write(f'{res}/mipmap-anydpi-v26/ic_launcher.xml',
          '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
          '    <background android:drawable="@android:color/black" />\n'
          '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
          '    <monochrome android:drawable="@drawable/ic_launcher_monochrome" />\n'
          '</adaptive-icon>\n')
    for name, size in (('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)):
        put(f'{res}/mipmap-{name}/ic_launcher.png',
            rounded(render(mark(*plain), size * 4), .04, .2).resize((size, size), Image.LANCZOS))

    for size in (192, 512):
        put(f'web/icons/Icon-{size}.png', rounded(render(tile, size), 0, .22))
        put(f'web/icons/Icon-maskable-{size}.png', render(tile, size).convert('RGB'))
    put('web/favicon.png', rounded(render(tile, 64), 0, .22))


if __name__ == '__main__':
    for name, make in ARTS.items():
        with open(f'{ROOT}/assets/art/{name}.svg', 'w') as f:
            f.write(make().svg())
    icons()
    if len(sys.argv) > 1:
        from PIL import Image, ImageDraw
        sheet = Image.new('RGB', (2 * 320 * 6, 2 * 230 * 6), '#FCFCFC')
        d = ImageDraw.Draw(sheet)
        for i, make in enumerate(ARTS.values()):
            make().draw(d, 6, (i % 2) * 320, (i // 2) * 230)
        sheet = sheet.resize((1280, 920), Image.LANCZOS)
        sheet.paste(render(mark(), 120), (580, 400))
        sheet.save(sys.argv[1])
