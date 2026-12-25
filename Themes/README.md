# Wave themes

A theme is a small text file ending in `.wavetheme`. The easiest way to make one is Settings > Themes > New Theme, then right-click it and choose Export. You can also write one by hand:

```json
{
  "name": "Neon Rain",
  "author": "Optional",
  "dark": { "background": "#0B0716", "text": "#F3EDFF", "accent": "#FF4FA3" }
}
```

Include `dark`, `light` or both. Each needs `background` and `text`. Wave works out the rest unless you set it:

| Name | What it colors |
|---|---|
| `accent` | Play button, seek bar, selected items |
| `onAccent` | Text and symbols on the accent |
| `backgroundEnd` | Bottom of a background that fades between two colors |
| `surface` | Panels, cards and covers that are loading |
| `sidebar` | Sidebar |
| `secondaryText`, `faint` | Quieter text |
| `line`, `hover` | Dividers, and rows under the pointer |
| `glass` | Tint of the player and buttons |

Colors look like `#1A2B3C`, or `#1A2B3C80` to make them see-through.

`settings` is optional and carries the rest of a look, such as fonts, corners and lyrics. Turn on "Include my other settings" in the theme editor to fill it in. Wave asks before applying it, and ignores anything that isn't about looks.

To add a theme, double-click the file, drop it on Settings > Themes, or choose Import. A theme can't run code or reach the internet.
