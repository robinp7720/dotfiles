"""Test the trial console copy using synthetic fbdev metadata and memory only."""
from pathlib import Path
import runpy
import struct

code = runpy.run_path(str(Path(__file__).resolve().parents[1] / 'tools/greeter/boot/trial/observe.py'))
stride = code['console_stride']
hidden = code['hidden']
padded = code['padded_image']
width, height, pitch = 2880, 1800, 12288
fixed = struct.pack('<16s8x4I8xI', b'xedrmfb', pitch * height, 0, 0, 2, pitch)
fields = [width, height, width, height, 0, 0, 32, 0, 16, 8, 0, 8, 8, 0, 0, 8, 0] + [0]*23
variable = struct.pack('<40I', *fields)
assert stride(fixed, variable) == pitch
assert stride(fixed.replace(b'xedrmfb', b'otherfb'), variable) is None
assert stride(fixed[:-4] + struct.pack('<I', 1024), variable) is None
for index in (0, 1, 2, 3, 4, 5, 6, 8, 11, 14, 20, 34):
    wrong = fields.copy()
    wrong[index] += 1
    assert stride(fixed, struct.pack('<40I', *wrong)) is None
assert hidden('graphics', [('1000', ('Hyprland',))])
assert not hidden('text', [('1000', ('Hyprland',))])
assert not hidden('graphics', [('1000', ('[fbcon]',))])
assert not hidden('graphics', [('1100', ('Hyprland',))])
assert not hidden('graphics', [])
splash = [('1000', ('plymouthd',))]
assert hidden('graphics', splash, 'plymouthd')
assert not hidden('graphics', splash)
assert not hidden('text', splash, 'plymouthd')
assert not hidden('graphics', [('1000', ('[fbcon]',))], 'plymouthd')
assert not hidden('graphics', [('1000', ('Hyprland',))], 'plymouthd')
assert not hidden('graphics', [('1100', ('plymouthd',))], 'plymouthd')
rows = [bytes([y % 251])*width*4 for y in range(height)]
image = padded(b''.join(rows), pitch)
assert len(image) == pitch * height
for y, row in enumerate(rows):
    assert image[y*pitch:(y+1)*pitch] == row.ljust(pitch, b'\0')
print('Console format, display ownership and padded scanlines passed.')
