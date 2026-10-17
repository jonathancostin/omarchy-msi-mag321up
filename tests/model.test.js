const M = require('../Model.js'), a = require('assert')

// Real `ddcutil detect --brief` from a MAG321UP OLED (ddcutil 2.x).
const mag = `Display 1
   I2C bus:          /dev/i2c-4
   DRM connector:    card1-DP-1
   drm_connector_id: 111
   Monitor:          MSI:MAG321UP OLED:

`
a.deepStrictEqual(M.parseDetect(mag), [{ bus: '4', mfg: 'MSI', model: 'MAG321UP OLED' }], 'real detect')

const two = `Display 1
   I2C bus:          /dev/i2c-5
   DRM connector:    card1-eDP-1
   Monitor:          BOE:NE135:

Display 2
   I2C bus:          /dev/i2c-12
   Monitor:          MSI:MAG274QRF:

Display 3
   I2C bus:          /dev/i2c-4
   Monitor:          MSI:MAG321UP OLED:
`
a.strictEqual(M.pickBus(M.parseDetect(two)), '4', 'MAG321UP wins over an earlier MSI')
a.strictEqual(M.pickBus(M.parseDetect(two.replace('MAG321UP OLED', 'G274'))), '12', 'first MSI fallback')
a.strictEqual(M.pickBus(M.parseDetect('Display 1\n   I2C bus: /dev/i2c-3\n   Monitor: DEL:U2720Q:\n')), '', 'no MSI')
a.strictEqual(M.pickBus(M.parseDetect('No displays found.\n')), '', 'empty')

// Real `ddcutil --brief getvcp 10 12 14 16 18 1a 60 62 87` from the MAG321UP.
a.deepStrictEqual(M.parseBrief(`VCP 10 C 70 100
VCP 12 C 70 100
VCP 14 CNC x00 x0b x00 x01
VCP 16 C 100 100
VCP 18 C 100 100
VCP 1A C 100 100
VCP 60 SNC x12
VCP 62 CNC x00 x64 x00 x32
VCP 87 C 0 5
`), { 0x10: 70, 0x12: 70, 0x14: 1, 0x16: 100, 0x18: 100, 0x1a: 100, 0x60: 0x12, 0x62: 50, 0x87: 0 }, 'real getvcp')
a.deepStrictEqual(M.parseBrief('VCP 62 ERR\nVCP 10 C 5 100\n'), { 0x10: 5 }, 'errored code is skipped')
a.deepStrictEqual(M.readArgs(), ['10', '12', '14', '16', '18', '1a', '60', '62', '87'])

a.strictEqual(M.step(M.PRESETS, 'cool', -1), 'cool', 'stops at first')
a.strictEqual(M.step(M.PRESETS, 'warm', 1), 'custom')
a.strictEqual(M.step(M.PRESETS, 'custom', 1), 'custom', 'stops at last')
a.strictEqual(M.step(M.PRESETS, '', 1), 'cool', 'unknown preset lands on first')
a.strictEqual(M.step(M.INPUTS, 0x99, 1), 0x0f, 'unknown input lands on first')

// Write and read codes observed on the MAG321UP (see Model.js).
a.deepStrictEqual(['cool', 'normal', 'warm', 'custom'].map(M.presetWrite), [0x06, 0x05, 0x04, 0x0b])
a.deepStrictEqual([0xff, 0x05, 0x06, 0x08, 0x01, 0x0b].map(M.presetFromRead),
                  ['cool', 'cool', 'normal', 'warm', 'custom', 'custom'])
a.strictEqual(M.presetFromRead(0x02), '', 'unmapped read')
a.strictEqual(M.presetWrite('srgb'), -1)

a.strictEqual(M.resolve(M.INPUTS, 'hdmi2'), 0x12)
a.strictEqual(M.resolve(M.INPUTS, 'DP-1'), 0x0f)
a.strictEqual(M.resolve(M.INPUTS, '0x11'), 0x11)
a.strictEqual(M.resolve(M.INPUTS, 'usb-c'), null)
a.strictEqual(M.resolve(M.PRESETS, 'Warm'), 'warm')
a.strictEqual(M.resolve(M.PRESETS, 'srgb'), null)
a.strictEqual(M.resolve(M.PRESETS, '6'), null, 'raw codes are not preset names')
a.strictEqual(M.labelFor(M.INPUTS, 0x12), 'HDMI-2')
a.strictEqual(M.labelFor(M.INPUTS, 0x13), '0x13')
a.strictEqual(M.labelFor(M.PRESETS, ''), 'Unknown')

let q = M.enqueue({}, 0x10, 40)
q = M.enqueue(q, 0x12, 60)
q = M.enqueue(q, 0x10, 45)
const first = M.takeNext(q)
a.deepStrictEqual([first.code, first.value], [0x10, 45], 'newest value per code wins')
a.deepStrictEqual(M.takeNext(first.rest).rest, {})
a.strictEqual(M.takeNext({}), null)

console.log('ok')
