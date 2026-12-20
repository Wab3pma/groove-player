"""Generate Groove's launcher icons from the app's sunset palette."""
from pathlib import Path
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parent.parent
size = 1024
icon = Image.new('RGBA', (size, size), (0, 0, 0, 0))
mask = Image.new('L', (size, size))
ImageDraw.Draw(mask).rounded_rectangle((8, 8, 1016, 1016), radius=240, fill=255)
gradient = Image.new('RGBA', (size, size))
pixels = gradient.load()
for y in range(size):
    for x in range(size):
        t = (x + y) / (2 * (size - 1))
        if t < .5:
            a, b, u = (247, 191, 106), (236, 67, 66), t * 2
        else:
            a, b, u = (236, 67, 66), (230, 122, 180), (t - .5) * 2
        pixels[x, y] = tuple(round(a[i] * (1 - u) + b[i] * u) for i in range(3)) + (255,)
icon.paste(gradient, (0, 0), mask)
draw = ImageDraw.Draw(icon)
draw.ellipse((147, 147, 877, 877), fill=(43, 17, 33, 245))
for x, height in [(315, 175), (430, 315), (545, 415), (660, 225)]:
    draw.rounded_rectangle((x, (size-height)//2, x+62, (size+height)//2), radius=31, fill=(255, 217, 184, 255))

for density, pixelsize in [('mdpi', 48), ('hdpi', 72), ('xhdpi', 96), ('xxhdpi', 144), ('xxxhdpi', 192)]:
    path = root / 'android' / 'app' / 'src' / 'main' / 'res' / f'mipmap-{density}' / 'ic_launcher.png'
    icon.resize((pixelsize, pixelsize), Image.Resampling.LANCZOS).save(path)
icon.save(root / 'windows' / 'runner' / 'resources' / 'app_icon.ico',
          sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
