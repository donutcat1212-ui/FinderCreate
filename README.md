# FinderCreate

**Right-click to create a new file in Finder, just like in Windows Explorer.**

**[Download FinderCreate for Mac (.dmg)](https://github.com/donutcat1212-ui/FinderCreate/releases/latest/download/FinderCreate.dmg)** · [First launch](#first-launch) · [По-русски](README.ru.md)

macOS 14 or later · Apple silicon and Intel · English and Russian

When I switched from Windows to Mac, I really missed **Right-click → New → Text Document**. I also missed being able to click the address bar, paste a path and hit Enter. I wrote FinderCreate so I could do both in Finder.

[![FinderCreate in Finder. Create Ideas.txt and navigate to a folder using the path bar.](Docs/FinderCreate.gif)](https://github.com/donutcat1212-ui/FinderCreate/releases/latest/download/FinderCreate.mp4)

[Download the 22-second screen recording (MP4)](https://github.com/donutcat1212-ui/FinderCreate/releases/latest/download/FinderCreate.mp4)

## First launch

1. Open the DMG, drag **FinderCreate** to **Applications**, then launch it from there.
2. If macOS says it cannot verify the developer, follow [Apple’s instructions](https://support.apple.com/en-us/102445). This build uses an ad hoc signature and has not been notarized. Only if you trust this download, go to **System Settings → Privacy & Security → Open Anyway** for FinderCreate.
3. In FinderCreate, click **Open Accessibility Settings** and enable FinderCreate. It uses Accessibility to follow the Finder menu and path bar. Allow control of Finder when macOS asks so the app can rename files and open folders.

The document icon with a plus sign opens settings in the menu bar. You can turn off **Open at login** under **General**. macOS may also ask about access to other apps’ data because FinderCreate shares templates with its Finder extension.

## Create a new file with a right-click

Right-click an empty spot in a Finder window or on the desktop. Hover over **Quick Actions** next to the context menu and choose **New Text File**. The file appears in that folder, ready to rename.

Text, Word, Excel and PowerPoint are visible by default. Hold **Option** to see the full menu, including Markdown, CSV, RTF, JSON, Python and ENV.

On empty space, FinderCreate draws its own panel alongside Finder’s menu. For selected items and sidebar folders, the Finder Sync extension adds a **New** submenu.

If the name is taken, FinderCreate appends a number, such as `Untitled Document (2).docx`. You can rename the file immediately. On the desktop, Finder controls icon placement when sorting or stacks are enabled.

### Use your own templates

Open **Settings → New File Menu** from the menu bar. Drag a file into a group to add a copy as a template. For example, add a report with your usual headings, label it “New Weekly Report” and set the file name to “Report”. Changes to the original file do not update this copy. Use **Replace Template** to refresh it.

Drag formats to reorder them, show them only with Option, or hide them. The interface follows your macOS language preferences. Your custom labels and names stay in place when the language changes.

## Use the Finder path bar like the Windows address bar

In Finder, enable **View → Show Path Bar**. Click the empty part of the bar, or Option-click the last segment if there is no space. The field selects the full path of the selected item. With multiple items or no selection, it uses the current folder.

- **Command-C** copies the selected path.
- **Return** opens a folder or selects a file in Finder. Try pasting `~/Downloads` and pressing **Return**.
- **Escape** restores the path bar.

## For developers

### Install from source

You’ll need Xcode Command Line Tools. If you already have the source, start in the project folder and skip the first two commands.

```sh
git clone https://github.com/donutcat1212-ui/FinderCreate.git
cd FinderCreate
./build.sh install
open "$HOME/Applications/FinderCreate.app"
```

This replaces the local FinderCreate installation in `~/Applications` and registers the extension. The script uses a local signing identity named `Local Finder New File Code Signing` if present and ad hoc signing otherwise. Set `FINDERCREATE_SIGN_IDENTITY` to select a different identity. This is a source build without notarization.

To check whether the Finder Sync extension is registered, run `pluginkit -m -i local.george.FinderCreate.Extension`.

### Build and test without installing

```sh
./build.sh build
./test.sh
```

The build prints the path to the app in the user cache. The tests build the app and extension in a temporary directory, verify their signatures and exercise the template catalog in both languages. They do not install the app or interact with Finder.

### Build the universal disk image

With `dmgbuild` 2.0.0 on your PATH, run `./package.sh`. It builds both architectures, verifies the disk image and writes `FinderCreate.dmg` and its SHA-256 checksum to `build/`.
