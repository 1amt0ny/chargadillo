# chargadillo

menu bar app that stops your macbook from charging past whatever % you pick. goes lower than the 80% apple stops at. also there's an armadillo

<img src="docs/panel.png" width="320" alt="the panel">

## what it does

- charge limit anywhere from 20 to 100%
- if you're already over the limit it runs off the battery until it's back down
- charge to 100% before a trip, or on a schedule
- pauses charging if the battery gets too hot
- low power / high power switch
- shows where the power is going. the armadillo is your mac and its belly is the battery

<img src="docs/burrow.gif" width="312" alt="the armadillo in its burrow">

## install

needs macOS 27. there's no download, you build it yourself (takes like a minute)

```bash
xcode-select --install   # skip if you already have it
git clone https://github.com/1amt0ny/chargadillo.git
cd chargadillo
scripts/install-app.sh
```

then click the armadillo, hit Set Up… and type your password. that installs a small helper that runs as root in the background, because changing the limit needs root. it doesn't connect to the internet. it's called local.chargecontrol.helper, after the app's old name

quit AlDente or batt first or they'll fight over the limit

## remove

Options > Remove Helper…, then delete the app. check your battery settings after, it should be back on apple's 80% limit

## heads up

- only tested on my macbook pro (M5 Pro, macOS 27.3.1)
- it uses private apple stuff, so a macOS update could break it
- the heat pause, the schedule and a full trip charge haven't been tested on a real battery yet
- no warranty, use at your own risk

## credits

the part that actually sets the limit comes from [batt](https://github.com/charlie0129/batt), more in [NOTICE.md](NOTICE.md)

license is [GPL-2.0](LICENSE), same as batt
