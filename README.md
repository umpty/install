<img src=".github/logo.svg" width="72" height="72" alt="">

# install

Installs and updates umpty programs on Linux, macOS and Windows.

## Install a program

Linux and macOS:

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- <name>
```

Windows:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/umpty/install/main/install.ps1))) -Name <name>
```

It downloads the latest release for the machine, checks it against the published checksum and puts the program in `~/.local/bin`, or in `%LOCALAPPDATA%\umpty\bin` on Windows. No administrator rights are needed. A file that another tool put there is never overwritten.

## Update

Run the same command again. To update every umpty program at once:

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- --update
```

On Windows replace `-Name <name>` with `-Update`.

## Other uses

| Linux and macOS | Windows | Does |
|---|---|---|
| `<name>@1.2.0` | `-Name <name>@1.2.0` | Installs that version, also an older one |
| `--list` | `-List` | Shows what is installed |
| `--remove <name>` | `-Remove -Name <name>` | Removes a program |

`UMPTY_BIN` changes the directory a program goes to. It is remembered for updates and removal, and installing again with another directory moves the program.

## Development

```sh
test/install.sh
```

runs the tests against a local server. On Windows run `test/install.ps1`.

## License

[MIT](LICENSE)
