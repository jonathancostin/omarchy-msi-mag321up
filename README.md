# MSI MAG321UP OLED for Omarchy

![The plugin's popup](preview.png)

An Omarchy bar widget for the MSI MAG321UP OLED, using DDC/CI. Click the monitor icon in the bar to open its popup.

Status: private repository, version 0.1.0, tested only on the MAG321UP OLED.

- **Brightness**, 0 to 100. You can also scroll on the bar icon.
- **Contrast**, 0 to 100.
- **Speaker volume**, 0 to 100.
- **Sharpness**, 0 to 5.
- **Color preset**: Cool, Normal, Warm or Custom, the same names the OSD's Color Temperature menu uses. Picking **Custom** shows red, green and blue gain sliders.
- **Input source**: DP-1, DP-2, HDMI-1 or HDMI-2.
- **Turn off display**: press once to arm it, then again within four seconds.

Keyboard: `j`/`k` move between rows and `h`/`l` adjust. On the input row, `h`/`l` choose an input and Enter switches to it. On the power row, press Enter twice.

## What it can't do

MSI's own features, such as picture modes, OLED Care, HDR and Night Vision, aren't available over DDC/CI. The MAG321UP rejects the manufacturer codes (`0xFD`, `0xFF`), so this plugin only has the standard MCCS controls listed above.

The color preset code (`0x14`) doesn't follow the MCCS standard on this monitor. Each written value selects a different OSD setting than its standard name suggests, and reading it back returns yet another code. The plugin uses a map built by writing each code and checking the OSD by eye. Two consequences:

- The OSD's **sRGB** setting has no known DDC code, so the plugin doesn't offer it.
- The readback seems to reflect only the last DDC write. If you change the preset with the monitor's buttons, the popup may show the old one until you pick a preset in the popup.

## Requirements

- Omarchy 4, which includes `ddcutil`.
- DDC/CI turned on in the monitor's on-screen menu.

If `ddcutil detect` lists your monitor, you're ready. If the command is missing, run `omarchy pkg add ddcutil`.

## Install

This repository is private. Installing it needs a GitHub account with access to `jonathancostin/omarchy-msi-mag321up`.

`omarchy plugin add` runs `git clone` without prompting for credentials (no terminal password prompt, SSH in batch mode), so a plain HTTPS URL fails for a private repo unless git already has credentials. Use the SSH URL, with a key on your GitHub account loaded in your SSH agent:

```sh
omarchy plugin add git@github.com:jonathancostin/omarchy-msi-mag321up.git --enable
```

Or, if you use the GitHub CLI, let it supply git credentials for HTTPS first:

```sh
gh auth login
gh auth setup-git
omarchy plugin add https://github.com/jonathancostin/omarchy-msi-mag321up.git --enable
```

The plugin installs to `~/.config/omarchy/plugins/jonathancostin.msi-mag321up`. Updates fetch from the same URL, so they need the same access.

To update to the latest version:

```sh
omarchy plugin update jonathancostin.msi-mag321up
```

To remove it:

```sh
omarchy plugin remove jonathancostin.msi-mag321up
```

## Pick the monitor

The plugin looks for a MAG321UP on its own. If there isn't one, it uses the first MSI monitor it finds. To use a specific I2C bus, add `bus` to the widget's entry in `~/.config/omarchy/shell.json`:

```json
{ "id": "jonathancostin.msi-mag321up", "bus": "4" }
```

`ddcutil detect --brief` shows the bus number in the `I2C bus: /dev/i2c-N` line.

## Scripting

The popup's controls are also available over IPC:

```sh
quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor state
quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set brightness 40
quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set preset warm
quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set input hdmi-1
quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set power off
```

The names you can set are `brightness`, `contrast`, `volume`, `sharpness`, `red`, `green`, `blue`, `preset`, `input` and `power`.

## Other MSI monitors

This plugin has only been tested on the MAG321UP OLED. Brightness, contrast and volume are standard codes and should work on most MSI monitors. The color preset map is specific to the MAG321UP's firmware and is probably wrong for other models. If you try another model, please open an issue and say whether it worked.

## Development

Clone the repository (private; needs access):

```sh
gh repo clone jonathancostin/omarchy-msi-mag321up
# or
git clone git@github.com:jonathancostin/omarchy-msi-mag321up.git
```

Then, from the checkout:

```sh
node tests/model.test.js
omarchy plugin validate .
```

Edits to `Model.js` don't hot-reload. After `omarchy plugin update jonathancostin.msi-mag321up`, run `omarchy-restart-shell`.

## Layout

```text
manifest.json         plugin manifest (id jonathancostin.msi-mag321up, kind bar-widget)
MsiPanel.qml          bar widget and popup (entry point)
Model.js              DDC model and color preset map
tests/model.test.js   node tests
preview.png           screenshot used above
LICENSE
```

## License

MIT. See [LICENSE](LICENSE).
