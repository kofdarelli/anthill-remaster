"""The Windows program's icon from the original game's own launcher icon (res/drawable-hdpi/icon.png, 72 x 72, the
soldier ant with his cigar), HD-upscaled as the game's art is (tools/hd: Real-ESRGAN x4plus, 4x = 288 px; the
rounded corners' transparency enlarged smoothly), then 256 px and every size Windows asks for.
    python tools/pc/make_icon.py   ->  game/pc/icon.png (256 px), game/pc/icon.ico (16, 24, 32, 48, 64, 128, 256)"""
import os, shutil, subprocess, sys, tempfile
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
EXE = os.environ.get('ESRGAN', r'C:\Users\PC\Downloads\9heroes\project\build\tools\esrgan\realesrgan-ncnn-vulkan.exe')
SRC = os.path.join(ROOT, 'assets_original/apk/res/drawable-hdpi/icon.png')
OUT = os.path.join(ROOT, 'game/pc')

src = Image.open(SRC).convert('RGBA')
a = np.asarray(src).astype(np.float32)
# the colour under the transparent corners: the nearest opaque colour, so the model sees no black fringe
rgb = Image.fromarray(a[..., :3].astype(np.uint8))
tmp = tempfile.mkdtemp(prefix='icon_', dir=os.path.join(ROOT, 'build'))
i_, o_ = os.path.join(tmp, 'i'), os.path.join(tmp, 'o')
os.mkdir(i_); os.mkdir(o_)
rgb.save(os.path.join(i_, 'icon.png'))
r = subprocess.run([EXE, '-i', i_, '-o', o_, '-n', 'realesrgan-x4plus', '-s', '4', '-f', 'png',
                    '-m', os.path.join(os.path.dirname(EXE), 'models')], capture_output=True, text=True)
if r.returncode or not os.path.exists(os.path.join(o_, 'icon.png')):
    sys.exit('upscaler failed: ' + r.stderr[-600:])
big = Image.open(os.path.join(o_, 'icon.png')).convert('RGB')
shutil.rmtree(tmp)
alpha = src.getchannel('A').resize(big.size, Image.BICUBIC)
big.putalpha(alpha)
icon = big.resize((256, 256), Image.LANCZOS)
icon.save(os.path.join(OUT, 'icon.png'))
icon.save(os.path.join(OUT, 'icon.ico'), sizes=[(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)])
print('icon.png, icon.ico ->', OUT)
