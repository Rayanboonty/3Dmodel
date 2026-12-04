GalaxyIOS 1.36 · Studio 1.27

**Studio: no more "restart the PC" when WSL and Ubuntu are already installed.** Studio only accepted an Ubuntu named exactly "Ubuntu-24.04"; a plain "Ubuntu" (what `wsl --install` gives) looked missing, and any failure was reported as "Windows needs to restart", which hid Do everything. Studio now uses the Ubuntu you already have, asks for a restart only when WSL itself was just turned on, shows the real error otherwise, and keeps Do everything available ("Try again without restarting").

The app is unchanged apart from the version (it ships with Studio 1.27). Both update themselves.
