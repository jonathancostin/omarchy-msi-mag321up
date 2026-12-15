# MSI MAG321UP OLED for Omarchy

An [Omarchy](https://omarchy.org/) bar widget for the MSI MAG321UP OLED over DDC/CI, covering brightness, contrast, volume, sharpness, color preset, RGB gain, input sources, profiles and power off.

```sh
omarchy plugin add https://github.com/jonathancostin/omarchy-msi-mag321up.git --enable
```

<table>
  <tr valign="top">
    <td><img src="preview.png" alt="Day profile panel" width="300"></td>
    <td><img src="preview-custom.png" alt="Custom preset panel with RGB gains" width="300"></td>
  </tr>
</table>

Shown with simulated ddcutil readings.

## Controls

- Brightness, contrast and volume, 0 to 100. Scroll the bar icon for steps of 5, using Omarchy's brightness feedback.
- Sharpness, 0 to 5.
- Color preset: Cool, Normal, Warm or Custom. Custom shows red, green and blue gains, 0 to 100.
- Input: DP, 0x10, HDMI-1 or HDMI-2. See [Monitor and input selection](#monitor-and-input-selection).
- Profiles: Day, Evening, Custom and Save. See [Profiles](#profiles).
- Power off: two activations within four seconds in the panel or keyboard; closing the panel disarms it. IPC `set power off` acts without confirmation.

Unavailable controls are disabled; offline or unsupported writes return an error and are not queued.

## Profiles

| Button | Action |
| --- | --- |
| Day | Brightness 70, contrast 70, Normal preset |
| Evening | Brightness 30, contrast 70, Warm preset |
| Custom | Applies the saved Custom profile |
| Save | Stores current brightness, contrast, preset and, only for Custom, RGB gains |

Profiles are stored locally and contain no input or power setting.

## Keyboard

`j` and `k` move rows; `h` and `l` adjust or move a choice; Enter activates. On the profile row, choose Day, Evening, Custom or Save with `h` and `l` and press Enter to apply or save. Enter commits an input and operates the two-step power row.

## Install and troubleshooting

Requires Omarchy 4, `ddcutil`, DDC/CI enabled in the monitor OSD, and `MSI:MAG321UP OLED` or `MSI:MAG321UP` in `ddcutil detect --brief`. Missing `ddcutil`: run `omarchy pkg add ddcutil`.

Update:

```sh
omarchy plugin update jonathancostin.msi-mag321up
```

Remove with `omarchy plugin remove jonathancostin.msi-mag321up`.

No monitor: check DDC/CI, the cable, `ddcutil detect --brief`, or set `bus`. Silent monitor or unavailable controls: check OSD locks and HDR mode, since HDR can limit some OSD controls; reopen the panel or call `refresh`.

## Monitor and input selection

Auto-detection requires the exact model and never falls back to another MSI display. Set `bus` in the widget entry in `~/.config/omarchy/shell.json` from the `I2C bus: /dev/i2c-N` line of `ddcutil detect --brief`. An override trusts that bus, so point it only at the MAG321UP.

```json
{ "id": "jonathancostin.msi-mag321up", "bus": "4" }
```

MSI's manual lists DP, USB-C, HDMI-1 and HDMI-2; the firmware advertises 0x0f, 0x10, 0x11 and 0x12, and only HDMI-2 (0x12) has been matched. Defaults: DP (0x0f), 0x10, HDMI-1 (0x11), HDMI-2 (0x12); USB-C is not assumed to be DP-2.

To find USB-C, select it with the physical OSD while a source is connected, then run:

```sh
ddcutil --bus N --brief getvcp 60
```

If it shows `x10` or `x0f` (for example `VCP 60 SNC x10`), add `"typeCCode": "0x10"` or `"0x0f"` to the widget entry; that code becomes USB-C and the other becomes DP. Never write VCP 60 to probe: IPC `set input` switches immediately, and an unconnected input blanks the screen, so the keyboard commits with Enter.

## Model-specific limits

Picture modes, OLED Care, HDR and Night Vision are unavailable over DDC/CI; codes 0xFD and 0xFF are rejected. Preset code 0x14 is non-standard: writes pick different OSD Color Temperature settings than MCCS names suggest, and reads return another code. The firmware 0.1 map:

| Preset | Write | Readback |
| --- | --- | --- |
| Cool | 0x06 | 0xff, 0x05 |
| Normal | 0x05 | 0x06 |
| Warm | 0x04 | 0x08 |
| Custom | 0x0b | 0x01, 0x0b |

sRGB has no known code and is not offered. The preset shown is the last DDC setting, so monitor-button changes do not appear until you pick a preset in the panel.

## IPC

The IPC target is `jonathancostin.msi-mag321up.monitor`. Define a helper:

```sh
msi() { quickshell -p "$OMARCHY_PATH/shell" ipc call jonathancostin.msi-mag321up.monitor "$@"; }
msi state
msi refresh
msi set brightness 40
msi set profile evening
```

To store the current settings as the Custom profile, run `msi set save custom`; this overwrites the saved Custom profile.

| `set` name | Value |
| --- | --- |
| brightness, contrast, volume, red, green, blue | Whole decimal 0 to 100 |
| sharpness | Whole decimal 0 to 5 |
| preset | cool, normal, warm or custom |
| input | Label (dp, 0x10, hdmi-1, hdmi-2), exact decimal or hex, or legacy dp-1/dp-2 for 0x0f/0x10 |
| profile | day, evening or custom |
| save | custom |
| power | off |

`state` returns JSON with brightness, contrast, volume, sharpness, preset, red, green, blue, input, rows, status, bus, queued, lastError and unavailable. Status is ready, missing, detecting or silent; queued includes the in-flight write. A successful `set` returns state JSON for an accepted write, not a confirmed monitor value; partial reads can be temporary. Bad values, unknown names and unavailable controls return plain error text.

## Development

```sh
node tests/model.test.js
omarchy plugin validate .
```

Tests cover `Model.js` only, not QML. Saving plugin files reloads the widget; run `omarchy restart shell` if needed. Only the firmware 0.1 preset map is hardware-checked; profiles, availability, relabeling, parsing and write safety use model tests and simulated DDC readings, not hardware verification.

Structure follows [omarchy-benq-rd270q](https://github.com/lnhdb/omarchy-benq-rd270q) and Omarchy's monitor panel. References: [MSI manual v1.2](https://download-2.msi.com/archive/mnu_exe/monitor/MAG_321UP_QD-OLEDv1.2_English.pdf) and ddcutil's [getvcp](https://www.ddcutil.com/command_getvcp/), [setvcp](https://www.ddcutil.com/command_setvcp/) and [display selection](https://www.ddcutil.com/display_selection/) pages. MIT, see [LICENSE](LICENSE).
