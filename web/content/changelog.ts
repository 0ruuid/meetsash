import type { Release } from "./types";

export const releases: Release[] = [
  {
    version: "1.1.0",
    date: "2026-12-26",
    title: "A new look",
    added: [
      { icon: "display", text: "**Day and dusk.** The app now looks like this website. Light mode is the day sky, and dark mode is dusk.", art: "day-dusk" },
      { icon: "board", text: "**Windows on the line.** The menu-bar board shows your open windows as cabins. Click one to go to its window.", art: "board" },
      { icon: "widths", text: "**Settings you can see.** Layout, Focus and Gestures have a small Mac that follows each change you make.", art: "settings" },
      { icon: "open", text: "**A warm welcome.** The first screen explains the one permission, then shows three shortcuts to start with.", art: "welcome" },
      { icon: "slide", text: "**A new mini-map.** The row appears as cabins on a cable while you move along it.", art: "mini-map" },
      { icon: "layouts", text: "**Our own icons.** Every icon in the app is drawn for Sash, the same as the ones here.", art: "icons" },
      { icon: "download", text: "**Drag it in.** The download opens to a painted window that shows where to drag Sash.", art: "disk" },
    ],
    notes: [
      "Updating: drag the new Sash to Applications, then remove Sash from the Accessibility list and add it again. macOS asks for this after each update.",
      "The download grew from 1.9 MB to 3.1 MB, for the pictures and the font.",
      "Still not tested on real hardware: Intel Macs, a second display, and three- or four-finger swipes.",
    ],
  },
  {
    version: "1.0.0",
    date: "2026-12-25",
    title: "The first public release",
    added: [
      { icon: "display", text: "**A strip for each display and Space.** Windows sit side by side, and a new one never shrinks the others." },
      { icon: "widths", text: "**Your own widths.** Step through six sizes, match every column to one width, or drag an edge." },
      { icon: "stack", text: "**Stacks and tabs.** Put windows above each other in a column, or show the column as tabs." },
      { icon: "layouts", text: "**Seven layouts.** Two to six windows at once, with one key to go back to the strip." },
      { icon: "slide", text: "**Smoother sliding.** Windows move together as a row, and focus changes hands once the row has landed." },
      { icon: "back", text: "**Your windows back when you quit.** Turn Sash off or quit it, and windows return to where they were." },
      { icon: "float", text: "**Floating windows.** Dialogs and fixed-size windows float by themselves, and you can set a rule for any app." },
      { icon: "keys", text: "**Four shortcut styles.** You can also record your own. [See every shortcut](/shortcuts)." },
      { icon: "touch", text: "**Slide by hand.** Hold ⌥ and scroll with two fingers." },
      { icon: "board", text: "**A menu-bar board.** There is also a focus border, dimming and a mini-map." },
      { icon: "file", text: "**A plain settings file.** Changes apply when you save, and the Settings window keeps your comments." },
      { icon: "terminal", text: "**Automation.** Use `sashctl` in a terminal and `sash://` links anywhere." },
    ],
    fixed: [
      "Locking the Mac or letting it sleep no longer disturbs the strip. Sash holds everything still until the screen is back.",
    ],
    notes: [
      "Needs macOS 14 or later. One app for Apple silicon and Intel.",
      "Sash is not notarised, so macOS blocks it the first time you open it. [The guide shows how to allow it](/guide).",
      "Not tested on real hardware yet: Intel Macs, a second display, and three- or four-finger swipes. The swipes are off by default.",
    ],
  },
];
