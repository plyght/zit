# zit

A Git TUI (Terminal User Interface) written in Zig.

zit adapts to your terminal's colorscheme, providing a clean and functional interface for Git repository management.

## Features

- **Terminal-Native Colors**: Automatically uses your terminal's colorscheme
- **Status View**: Browse and stage/unstage changed files
- **Commit History**: View commit log with navigation
- **Keyboard-Driven**: Vim-style navigation (j/k) and shortcuts
- **Zero Dependencies**: Pure Zig with raw terminal control

## Building

Requires Zig 0.13.0 or later:

```bash
zig build
```

## Running

```bash
zig build run
```

Or after building:

```bash
./zig-out/bin/zit
```

## Keybindings

| Key | Action |
|-----|--------|
| `j` / `↓` | Move down |
| `k` / `↑` | Move up |
| `s` | Stage/unstage file |
| `1` | Status view |
| `2` | Log view |
| `?` | Toggle help |
| `q` | Quit |

## Development

Format code:
```bash
zig build fmt
```

Check for errors:
```bash
zig build check
```

## Design Philosophy

zit embraces terminal-native design:
- Adapts to your terminal's colorscheme
- Unicode box-drawing characters for UI elements
- Clean, aligned layouts
- Minimal but purposeful decoration
- Text-mode precision

## License

MIT
