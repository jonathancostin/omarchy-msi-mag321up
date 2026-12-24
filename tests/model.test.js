const M = require('../Model.js'), a = require('assert')

// Real `ddcutil detect --brief` from a MAG321UP OLED.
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
a.strictEqual(M.pickBus(M.parseDetect(two)), '4', 'MAG321UP OLED wins over an earlier MSI')
a.strictEqual(M.pickBus(M.parseDetect(two.replace('MAG321UP OLED', 'MAG321UP'))), '4', 'MAG321UP without OLED suffix')
a.strictEqual(M.pickBus(M.parseDetect(two.replace('MAG321UP OLED', 'MAG274QRF'))), '', 'other MSI model is not a match')
a.strictEqual(M.pickBus(M.parseDetect(two.replace('MAG321UP OLED', 'MAG321UPX'))), '', 'model variant is not a match')
a.strictEqual(M.pickBus(M.parseDetect(two.replace('MAG321UP OLED', 'MAG321UP OLED Pro'))), '', 'longer model variant is not a match')
a.strictEqual(M.pickBus(M.parseDetect('Display 1\n   I2C bus: /dev/i2c-3\n   Monitor: DEL:MAG321UP:\n')), '', 'wrong manufacturer is not a match')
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
a.deepStrictEqual(M.parseBrief(`VCP 10 C 65 100
VCP 12 ERR
VCP 14 CNC x00 x0b x00 x01
VCP 16 C 100 100
VCP 18 ERR
VCP 1A C 95 100
VCP 60 SNC x12
VCP 62 ERR
VCP 87 ERR
`), { 0x10: 65, 0x14: 1, 0x16: 100, 0x1a: 95, 0x60: 0x12 }, 'partial getvcp keeps complete fields')
a.deepStrictEqual(M.parseBrief('VCP 10 C 40 100\nVCP 12 C abc 100\nVCP 14 CNC x00 x0b x00\nVCP 60 SNC xzz\n'), { 0x10: 40 }, 'malformed and truncated replies are skipped')
a.deepStrictEqual(M.parseBrief('VCP 10 C 40oops 100\nVCP 60 SNC x12oops\nVCP 12 C 50 100\n'), { 0x12: 50 }, 'malformed numeric prefixes are skipped')

// ddcutil exits 1 when any requested VCP code returns ERR. Every missing code
// must have an explicit VCP XX ERR line; a truncated reply is not a valid
// partial-availability read.
const partial = M.parseBriefReport(`VCP 10 C 65 100
VCP 12 ERR
VCP 14 CNC x00 x0b x00 x01
VCP 16 C 100 100
VCP 18 ERR
VCP 1A C 95 100
VCP 60 SNC x12
VCP 62 ERR
VCP 87 ERR
`)
a.deepStrictEqual(partial.values, { 0x10: 65, 0x14: 1, 0x16: 100, 0x1a: 95, 0x60: 0x12 }, 'partial values')
a.deepStrictEqual(partial.errors, { 0x12: true, 0x18: true, 0x62: true, 0x87: true }, 'explicit ERR codes')
a.deepStrictEqual(M.missingBriefCodes(partial, M.readArgs()), [], 'every missing code explicitly reported ERR')
const truncated = M.parseBriefReport('VCP 10 C 70 100\nVCP 12 C 60 100\n')
a.deepStrictEqual(M.missingBriefCodes(truncated, M.readArgs()),
  ['14', '16', '18', '1a', '60', '62', '87'], 'truncated non-zero output reports missing codes')
a.deepStrictEqual(M.missingBriefCodes(M.parseBriefReport('VCP 10 C 40 100\nVCP 12 C abc 100\n'), M.readArgs()),
  ['12', '14', '16', '18', '1a', '60', '62', '87'], 'malformed reply is not an explicit ERR')
a.deepStrictEqual(M.missingBriefCodes(M.parseBriefReport('VCP 10 C 70 100\nVCP 12 ERR\n'), ['10']), [],
  'brightness-only read ignores unrelated requested codes')

a.deepStrictEqual(M.readArgs(), ['10', '12', '14', '16', '18', '1a', '60', '62', '87'], 'full read')
a.deepStrictEqual(M.readArgs(true), ['10'], 'compact idle read is brightness only')

// Level writes let ddcutil verify the readback; preset/input/power cannot.
for (const code of [0x10, 0x12, 0x62, 0x87, 0x16, 0x18, 0x1a])
  a.strictEqual(M.verifyWrite(code), true, `level code ${M.hex(code)} is verified`)
for (const code of [0x14, 0x60, 0xd6])
  a.strictEqual(M.verifyWrite(code), false, `code ${M.hex(code)} is not verified`)

a.strictEqual(M.parseLevel(0, 100), 0)
a.strictEqual(M.parseLevel(100, 100), 100)
a.strictEqual(M.parseLevel('70', 100), 70)
a.strictEqual(M.parseLevel(55, 60), 55)
for (const bad of [null, undefined, '', ' ', '70.5', 70.5, '70px', '0x10', '-1', '101', 101,
                   NaN, Infinity, true, {}, '1e2', '+70', ' 70', '70 '])
  a.strictEqual(M.parseLevel(bad, 100), null, `malformed level ${String(bad)} is rejected`)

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

a.deepStrictEqual(M.INPUTS, [
  { value: 0x0f, label: 'DP' },
  { value: 0x10, label: '0x10' },
  { value: 0x11, label: 'HDMI-1' },
  { value: 0x12, label: 'HDMI-2' }
], 'default input labels do not guess the Type C port')
a.deepStrictEqual(M.inputsFor(''), M.INPUTS)
a.deepStrictEqual(M.inputsFor(), M.INPUTS)

const typeC10 = M.inputsFor('0x10')
a.deepStrictEqual(typeC10.map(option => option.value), [0x0f, 0x10, 0x11, 0x12])
a.strictEqual(M.labelFor(typeC10, 0x0f), 'DP')
a.strictEqual(M.labelFor(typeC10, 0x10), 'USB-C')
a.strictEqual(M.labelFor(typeC10, 0x11), 'HDMI-1')
a.strictEqual(M.labelFor(typeC10, 0x12), 'HDMI-2')
a.strictEqual(M.resolve(typeC10, 'usb-c'), 0x10)
a.strictEqual(M.resolve(typeC10, 'DP'), 0x0f)

const typeC0f = M.inputsFor('0x0f')
a.strictEqual(M.labelFor(typeC0f, 0x0f), 'USB-C')
a.strictEqual(M.labelFor(typeC0f, 0x10), 'DP')
a.strictEqual(M.resolve(typeC0f, 'usb-c'), 0x0f)
a.strictEqual(M.resolve(typeC0f, 'dp'), 0x10)
a.strictEqual(M.resolve(typeC0f, 'HDMI-2'), 0x12)

a.strictEqual(M.resolve(M.INPUTS, 'hdmi2'), 0x12)
a.strictEqual(M.resolve(M.INPUTS, 'HDMI-2'), 0x12)
a.strictEqual(M.resolve(M.INPUTS, 'DP'), 0x0f)
a.strictEqual(M.resolve(M.INPUTS, 'DP-1'), 0x0f, 'legacy DP-1 maps by code')
a.strictEqual(M.resolve(M.INPUTS, 'DP-2'), 0x10, 'legacy DP-2 maps by code')
a.strictEqual(M.resolve(M.INPUTS, '0x11'), 0x11)
a.strictEqual(M.resolve(M.INPUTS, '18'), 0x12)
a.strictEqual(M.resolve(M.INPUTS, 0x11), 0x11)
a.strictEqual(M.resolve(M.INPUTS, 'usb-c'), null)
a.strictEqual(M.resolve(M.INPUTS, '0x13'), null)
for (const bad of ['', ' ', '11x', '0x11x', '0x', 'x11', '11.0', 'hdmi2x', 'nope', '0x10!', '0x-10', 'DP-2!', 'HDMI2?'])
  a.strictEqual(M.resolve(M.INPUTS, bad), null, `garbage input ${JSON.stringify(bad)} is rejected`)
a.strictEqual(M.resolve(M.PRESETS, 'Warm'), 'warm')
a.strictEqual(M.resolve(M.PRESETS, 'srgb'), null)
a.strictEqual(M.resolve(M.PRESETS, '6'), null, 'raw codes are not preset names')
a.strictEqual(M.labelFor(M.INPUTS, 0x0f), 'DP')
a.strictEqual(M.labelFor(M.INPUTS, 0x10), '0x10')
a.strictEqual(M.labelFor(M.INPUTS, 0x12), 'HDMI-2')
a.strictEqual(M.labelFor(M.INPUTS, 0x13), '0x13')
a.strictEqual(M.labelFor(M.PRESETS, ''), 'Unknown')

a.deepStrictEqual(M.profile('day'), { brightness: 70, contrast: 70, preset: 'normal' }, 'day profile')
a.deepStrictEqual(M.profile('evening'), { brightness: 30, contrast: 70, preset: 'warm' }, 'evening profile')
a.strictEqual(M.profile('unknown'), null)
a.strictEqual(M.profile(''), null)
a.strictEqual(M.profile('custom'), null)

const custom = { brightness: 55, contrast: 65, preset: 'custom', red: 80, green: 90, blue: 75 }
a.deepStrictEqual(M.profile('custom', custom), custom, 'valid custom profile keeps RGB')
a.deepStrictEqual(M.profile('custom', { brightness: 55, contrast: 65, preset: 'warm', red: 80, green: 90, blue: 75 }),
                  { brightness: 55, contrast: 65, preset: 'warm' }, 'RGB is kept only for the custom preset')
const injected = M.profile('custom', { brightness: 50, contrast: 60, preset: 'custom', red: 10, green: 20, blue: 30,
                                       input: 0x12, power: true })
a.deepStrictEqual(injected, { brightness: 50, contrast: 60, preset: 'custom', red: 10, green: 20, blue: 30 },
                  'input and power cannot be injected into profiles')
for (const bad of [null, undefined, 'custom', {},
                   { brightness: 55, contrast: 65 },
                   { brightness: 55.5, contrast: 65, preset: 'normal' },
                   { brightness: '55x', contrast: 65, preset: 'normal' },
                   { brightness: 55, contrast: 101, preset: 'normal' },
                   { brightness: 55, contrast: 65, preset: 'srgb' },
                   { brightness: 55, contrast: 65, preset: 'custom', red: 101, green: 90, blue: 75 },
                   { brightness: 55, contrast: 65, preset: 'custom', red: '80x', green: 90, blue: 75 }])
  a.strictEqual(M.profile('custom', bad), null, 'invalid custom profile is rejected')

// QSettings writes profile JSON with embedded quotes escaped inside a quoted
// INI value; a disk readback must recover the exact stored profile.
const profileIni = '[jonathancostin.msi-mag321up]\n' +
  'custom="{\\"brightness\\":55,\\"contrast\\":65,\\"preset\\":\\"custom\\",\\"red\\":80,\\"green\\":90,\\"blue\\":75}"\n'
const profileRaw = M.parseIniValue(profileIni, 'jonathancostin.msi-mag321up', 'custom')
a.strictEqual(profileRaw,
  '{"brightness":55,"contrast":65,"preset":"custom","red":80,"green":90,"blue":75}',
  'QSettings INI value unescapes to the stored JSON')
a.deepStrictEqual(M.profile('custom', JSON.parse(profileRaw)),
  { brightness: 55, contrast: 65, preset: 'custom', red: 80, green: 90, blue: 75 },
  'disk readback parses back into the saved profile')
a.strictEqual(M.parseIniValue(profileIni, 'other', 'custom'), null, 'wrong section')
a.strictEqual(M.parseIniValue(profileIni, 'jonathancostin.msi-mag321up', 'missing'), null, 'missing key')
a.strictEqual(M.parseIniValue('', 'jonathancostin.msi-mag321up', 'custom'), null, 'empty file')
a.strictEqual(M.parseIniValue(null, 'jonathancostin.msi-mag321up', 'custom'), null, 'no file text')
a.strictEqual(M.parseIniValue('[s]\r\nk=plain=value\r\n', 's', 'k'), 'plain=value', 'unquoted CRLF value')
a.strictEqual(M.parseIniValue('[s]\nk="a\\\\b\\"c\\nd"\n', 's', 'k'), 'a\\b"c\nd', 'escaped backslash, quote and newline')

let q = M.enqueue({}, 0x10, 40)
q = M.enqueue(q, 0x12, 60)
q = M.enqueue(q, 0x10, 45)
const first = M.takeNext(q)
a.deepStrictEqual([first.code, first.value], [0x10, 45], 'newest value per code wins')
a.deepStrictEqual(M.takeNext(first.rest).rest, {})
a.strictEqual(M.takeNext({}), null)

console.log('ok')
