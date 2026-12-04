# Sal Abu's Arch Bootstrapper

The project living in the dot files directory is a bootstrapper that turns a fresh Arch Linux install into a keyboard-driven
Hyprland desktop (or a lean Arch-based server), with one interactive script.

## What it sets up

![image](/media/image.png)

- **Desktop:** Hyprland (Lua config) with the Noctalia shell: bar, launcher,
  lock screen, notifications.
- **Login screen:** greetd with the Noctalia greeter (default) or SDDM.
- **Terminal:** foot, zsh, tmux, Neovim (LSP, tree-sitter), yazi.
- **System:** GPU drivers, PipeWire, NetworkManager, ufw firewall,
  maintenance timers, zram, SSH and GPG.
- **Optional:** fingerprint login, autologin (with greetd on an encrypted
  disk, the keyring is unlocked with the disk password), fwupd firmware
  updates, extra apps, and your own [scripts](#scripts) cloned from a separate
  repository.

## Requirements

- An Arch Linux install that boots, and a user with sudo rights
- A network connection

## Quick start

```bash
git clone https://github.com/Sal-Abu/sal-abu-arch-bootstrapper.git && cd ~/sal-abu-arch-bootstrapper
bash install.sh 
```

## Launch options
--dry-run            # show every command, change nothing
--no-packages        # install configs only, no packages
--list               # components and extra apps
-h, --help           # shows all flags
--user NAME          # installs the user files for NAME instead of asking. NAME may be a new user.

## Scripts

This installation also gives the option of installing some shell scripts of mine that live in their ![own repository](https://github.com/Sal-Abu/sal-abu-scripts): The installer offers to clone it into a folder you choose. 

## Safe on existing systems

The installer checks the machine first and leaves alone anything that already
does a job, such as another network manager, firewall or login manager. Configs
it replaces are moved to `~/.dotfiles-backup-<date>/` along with a `restore.sh`
to undo the change. A summary of every choice is shown before anything runs.

## More

[GUIDE.md](GUIDE.md) covers the components, the manual equivalent of every
step, keybindings, troubleshooting and the repository layout. (Or it will once I add it to this repo)
