"""Our heavy tilt deck setups pick wheels, tires and spindles by names only this mod uses."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TILTDECK = ROOT / 'mod' / 'earth_freight' / 'vehicles' / 'tiltdeck'
# The wheel, tire and spindle slots of the heavy suspensions: other trailer mods (the TA trailer pack)
# reuse the game's part names for them with another wheel layout, and the game picks between the two
# copies at random, so the rims can vanish. Our setups name our own copies instead.
SLOTS_OF_SUSPENSION = {'tiltdeck_suspension_30ft_heavy': 'FR', 'tiltdeck_suspension_40ft_heavy': 'FMR'}


def our_parts():
    text = (TILTDECK / 'earth_freight_tiltdeck_heavy_wheels.jbeam').read_text(encoding='utf-8')
    return dict(re.findall(r'^"([A-Za-z0-9_]+)": \{.*?^    "slotType" : "([^"]+)"', text, re.M | re.S))


class TrailerWheelsTest(unittest.TestCase):
    def test_heavy_setups_name_every_clashing_slot_with_our_own_part(self):
        parts = our_parts()
        self.assertEqual(len(parts), 9, 'wheels, tires and spindles for 3 axles')
        checked = 0
        for pc in sorted(TILTDECK.glob('*.pc')):
            chosen = json.loads(pc.read_text(encoding='utf-8'))['parts']
            axles = next((a for s, a in SLOTS_OF_SUSPENSION.items() if s in chosen.values()), None)
            if not axles:
                continue
            checked += 1
            for axle in axles:
                for slot in (f'tiltdeck_wheel_{axle}_heavy', f'tiltdeck_wheeldata_{axle}_heavy',
                             f'tire_{axle}_16x7_tiltdeck_dually'):
                    part = chosen.get(slot, '')
                    self.assertTrue(part.startswith('earth_freight_'), f'{pc.name}: {slot} picks {part!r}')
                    self.assertEqual(parts.get(part), slot, f'{pc.name}: {part} fits {slot}')
        self.assertEqual(checked, 2, 'the 30 ft and 40 ft goosenecks')

    def test_our_wheels_take_our_tires(self):
        text = (TILTDECK / 'earth_freight_tiltdeck_heavy_wheels.jbeam').read_text(encoding='utf-8')
        names = re.findall(r'^"([A-Za-z0-9_]+)": \{', text, re.M)
        defaults = re.findall(r'^\s*\["tire_[FMR]_16x7_tiltdeck_dually", \[[^\]]*\], \[\],\s*"([^"]+)"', text, re.M)
        self.assertEqual(len(defaults), 3, 'a tire slot on each wheel')
        for name in names + defaults:
            self.assertTrue(name.startswith('earth_freight_'), name)


if __name__ == '__main__':
    unittest.main()
