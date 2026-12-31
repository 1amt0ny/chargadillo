# chargadillo

Menu bar app that stops your macbook from charging past whatever % you pick. It goes lower than the 80% Apple stops at. Also there's an armadillo

<img src="docs/armadillo.gif" width="570" alt="the armadillo in the menu bar and what it does">

It lives in your menu bar and the number is your battery

<img src="docs/panel.png" width="320" alt="the panel">

## What it does

- charge limit anywhere from 20 to 100%
- if you're already over the limit it runs off the battery until it's back down
- pick when it starts charging again, right away or 5, 10 or 20% lower
- charge to 100% before a trip, or on a schedule
- pauses charging if the battery gets too hot
- low power / high power switch
- shows where the power is going. the armadillo is your mac and its belly is the battery

<img src="docs/burrow.gif" width="312" alt="the armadillo in its burrow">

## Install

It needs macOS 27. there's no download, you build it yourself (~ 1 min)

```bash
xcode-select --install   # skip if you already have it
git clone https://github.com/1amt0ny/chargadillo.git
cd chargadillo
scripts/install-app.sh
```

Then click the armadillo, hit Set Up… and type your password. That installs a small helper that runs as root in the background, because changing the limit needs root. It doesn't connect to the internet

Quit other charging control apps first (if you have any) or they'll fight over the limit

## Update

```bash
git pull
scripts/install-app.sh
```

If the helper changed too, the app asks for your password again

## Remove

Options > Remove Helper…, then delete the app. Check your battery settings after, it should be back on apple's default setting. 

## Heads up

- it uses private apple stuff, so a macOS update could break it
- if you plug it in while it's shut down it'll probably charge past the limit until you turn it on
- no warranty, use at your own risk

## Credits

The part that actually sets the limit comes from [batt](https://github.com/charlie0129/batt), more in [NOTICE.md](NOTICE.md)

License is [GPL-2.0](LICENSE), same as batt
