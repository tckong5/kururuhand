# Kururuhand

[繁體中文](README.zh-Hant.md)

**You decide. It does the work.**

A robot hand for your Mac. Do something once and it learns it. Give it a number. From then on, type one line and the hand does the lot with the **real cursor**. Pull the trackpad while it works and it pulls back.

![Teach it once, give it a number, then type one line](docs/demo-en.gif)

```
1 28 2 5 1 41 3 17
```

| You type | It does |
|---|---|
| `1 28` | Sold **28** |
| `2 5` | Returned **5** |
| `1 41` | Sold **41** |
| `3 17` | Restocked **17** |

What each number means is up to you. Nothing is built in. The app follows the language of your Mac: English or Traditional Chinese.

> Some websites and apps do not allow automated input. Check their rules first, and look over what was entered.

## Download

**[Download Kururuhand.dmg](https://github.com/tckong5/kururuhand/releases/latest/download/Kururuhand.dmg)** for macOS 14 or later, Apple silicon.

1. Open the file and drag Kururuhand into Applications.
2. Open it. macOS blocks it the first time, because it is not notarised by Apple.
3. Go to **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Turn on the two [permissions](#permissions).

## Build it yourself

You need Swift. The Command Line Tools are enough: `xcode-select --install`

```bash
./make-app.sh
open Kururuhand.app
```

`./make-dmg.sh` makes the `Kururuhand.dmg` above.

## Permissions

In **System Settings → Privacy & Security**, turn on both, then quit and reopen the app.

| Permission | Used for |
|---|---|
| Accessibility | Moving the cursor, clicking, typing, noticing Esc |
| Screen Recording | Finding buttons by their words and looks |

After installing a new version, remove both and add them again. If you build it yourself with a signing certificate, they stay.

Everything runs on your Mac. Nothing is sent online.

## Teach it

1. Press **⌥T** and do the task once, as usual, in any app.
2. Press **⌥T** again.
3. What you typed is shown as separate words. **The yellow ones change every time.** Numbers are yellow to begin with; click any word to switch it.
4. Give it a number and a name, then press **Enter**.

It remembers the words and the look of a button, not just its position, so it still works when the window moves. Passwords are never recorded; it stops there and waits for you.

## Use it

Type the number, then what is different this time. Put as many as you like on one line, separated by spaces. Something with no yellow words needs only its number.

Every item is listed before you start, so check the list, then press **Enter**. **Start** stays grey while a number is unknown or a value is missing.

> Because only spaces separate the items, leaving out a number in the middle can shift the ones after it. The list shows this.

## While it works

You can tell that the hand has the cursor by the yellow edges of the screen, the label at the top right and the name beside the cursor. When they are gone, it is your turn.

- It **asks first** before a button that pays, deletes or sends, and before pressing Enter in another app.
- If it cannot find something, or cannot tell two buttons apart, it **stops at that item** and does not start the next one. Fix it and try again, do that step yourself, or stop.
- If the text does not appear, it does not go on to press Save.

## Shortcuts

| Keys | Action |
|---|---|
| Enter | Start |
| ⌥T | Teach / done |
| ⌥M | Take control / give it back |
| ⌥K | Go to the box |
| Esc | Stop |

Add **⌃** if another app uses one of these, for example **⌃⌥T**.

## Menu

- **Edit**: change numbers and names, delete, or open the **steps** to change what is clicked and typed, add a wait or a question, or try it.
- **Hand**: its size, how fast it goes, and how hard it pulls back. **Jumpy** makes it dodge, from 0 (off) to 3 (wild). Clicks are just as accurate.

## Limits

- Only the main display is used.
- Dragging and right-clicking cannot be taught.
- Words are read with OCR, so very small or unusual fonts may be missed.
- It cannot tell whether a page accepted what was saved. Look at the result.

## Files

What you taught is in `~/Library/Application Support/io.github.tckong5.kururuhand/moves/`, one folder each. Copy the folder to move it to another Mac. It includes small pictures of the buttons and whatever you typed while teaching.

| Folder | Contents |
|---|---|
| `Sources/Kururuhand` | The app |
| `Assets/Rig`, `Tools/hand` | The hand and the drawing it comes from |
| `Tests` | Run with `swift test --parallel` |

Text on screen is written as `L("English", "中文")`.

## Licence

The code is under the [MIT licence](LICENSE).

This is an unofficial fan project. The name and the swirl mark are inspired by Kururu from *Keroro Gunso* (*Sgt. Frog*), which belongs to its rights holders. They are not connected with this project, and the MIT licence does not cover their characters, names or marks.
