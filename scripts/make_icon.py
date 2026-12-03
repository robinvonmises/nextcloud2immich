"""Renders Resources/AppIcon.png (1024 px). Requires: pip install cairosvg pillow"""
import math, io, os, cairosvg
from PIL import Image, ImageFilter

cx = cy = 512
pts = []
for i in range(720):
    th = 2 * math.pi * i / 720; c, s = math.cos(th), math.sin(th); n = 5
    pts.append(f"{cx + 412 * math.copysign(abs(c) ** (2 / n), c):.1f},{cy + 412 * math.copysign(abs(s) ** (2 / n), s):.1f}")
sq = "M" + " L".join(pts) + " Z"

defs = '''<defs>
 <linearGradient id="bg" gradientUnits="userSpaceOnUse" x1="100" y1="100" x2="924" y2="924">
  <stop offset="0" stop-color="#1AA3E8"/><stop offset=".55" stop-color="#3A63C9"/><stop offset="1" stop-color="#5B3FB5"/></linearGradient>
 <linearGradient id="card" gradientUnits="userSpaceOnUse" x1="0" y1="330" x2="0" y2="800">
  <stop offset="0" stop-color="#FFFFFF"/><stop offset="1" stop-color="#E4ECFA"/></linearGradient>
 <linearGradient id="sky" gradientUnits="userSpaceOnUse" x1="0" y1="380" x2="0" y2="700">
  <stop offset="0" stop-color="#7FD0FF"/><stop offset="1" stop-color="#C9E9FF"/></linearGradient>
 <linearGradient id="hill1" gradientUnits="userSpaceOnUse" x1="0" y1="520" x2="0" y2="720">
  <stop offset="0" stop-color="#F7A440"/><stop offset="1" stop-color="#EE6A3A"/></linearGradient>
 <linearGradient id="hill2" gradientUnits="userSpaceOnUse" x1="0" y1="560" x2="0" y2="720">
  <stop offset="0" stop-color="#E9458A"/><stop offset="1" stop-color="#B93A9C"/></linearGradient>
 <clipPath id="photo"><rect x="372" y="392" width="380" height="290" rx="26"/></clipPath>
 <linearGradient id="rim" gradientUnits="userSpaceOnUse" x1="0" y1="100" x2="0" y2="924">
  <stop offset="0" stop-color="#A5E4FF"/><stop offset="1" stop-color="#7A5BE0" stop-opacity=".5"/></linearGradient>
</defs>'''

cloud = ('M300,470 a92,92 0 0 1 22,-181 a130,130 0 0 1 245,-30 a100,100 0 0 1 120,96 '
         'a86,86 0 0 1 -12,171 Z')

def svg(body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">{defs}{body}</svg>'

def render(s):
    return Image.open(io.BytesIO(cairosvg.svg2png(bytestring=s.encode(), output_width=1024, output_height=1024))).convert("RGBA")

cloud_layer = f'<path d="{cloud}" fill="#FFFFFF" opacity=".28" transform="translate(-20,20)"/>'
back_card = '<g transform="rotate(-9 560 560)"><rect x="340" y="370" width="420" height="330" rx="40" fill="#FFFFFF" opacity=".45"/></g>'
front = '''<g transform="rotate(5 560 560)">
 <rect x="350" y="370" width="424" height="400" rx="44" fill="url(#card)"/>
 <g clip-path="url(#photo)">
  <rect x="372" y="392" width="380" height="290" fill="url(#sky)"/>
  <circle cx="660" cy="470" r="40" fill="#FFD54A"/>
  <path d="M352,700 L480,540 L600,700 Z" fill="url(#hill1)"/>
  <path d="M500,700 L620,580 L780,700 Z" fill="url(#hill2)"/>
 </g>
 <rect x="372" y="708" width="150" height="20" rx="10" fill="#C5D3EE"/>
</g>'''
arrow = '''<g transform="translate(250,560)">
 <circle cx="0" cy="0" r="92" fill="#FFFFFF"/>
 <path d="M-40,8 L0,-36 L40,8 M0,-34 L0,46" fill="none" stroke="#3A63C9" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/>
</g>'''

plate = render(svg(f'<path d="{sq}" fill="url(#bg)"/><path d="{sq}" fill="none" stroke="url(#rim)" stroke-width="5"/>'))
pshadow = render(svg(f'<path d="{sq}" fill="#000" opacity=".35"/>')).filter(ImageFilter.GaussianBlur(18))
content = render(svg(cloud_layer + back_card + front + arrow))
cshadow = render(svg(back_card + front.replace('url(#card)', '#0A1F5C') + arrow.replace('#FFFFFF', '#0A1F5C'))).filter(ImageFilter.GaussianBlur(16))

out = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
out.alpha_composite(pshadow, (0, 12))
out.alpha_composite(plate)
r, g, b, a = cshadow.split(); cshadow.putalpha(a.point(lambda v: int(v * 0.4)))
clip = Image.new("RGBA", (1024, 1024)); shifted = Image.new("RGBA", (1024, 1024)); shifted.alpha_composite(cshadow, (0, 16))
clip.paste(shifted, (0, 0), plate.split()[3])
out.alpha_composite(clip)
out.alpha_composite(content)
root = os.path.join(os.path.dirname(__file__), "..")
out.save(os.path.join(root, "Resources", "AppIcon.png"))
out.resize((256, 256), Image.LANCZOS).save(os.path.join(root, "docs", "icon.png"))
