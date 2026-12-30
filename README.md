# sp4stitcher

Adds Microsoft's Surface Pro 4 drivers to a Windows 10 or 11 ISO, so the keyboard, trackpad, and touch work during setup.

![Windows 11 installing on a Surface Pro 4](images/installing.jpg)

I made this because my tiny11 USB booted on a Surface Pro 4, but nothing responded in setup: no touch, no Type Cover, no trackpad. The Surface has one USB port, and the installer was in it, so plugging in a keyboard wasn't an option either.

## What you need

- A PC running Windows 10 or 11
- A 64-bit (x64) Windows ISO, version 1903 or newer
- About 35 GB free on `C:`, or more if you save the new ISO there too
- A USB drive to boot from, set up with [Ventoy](https://www.ventoy.net) or [Rufus](https://rufus.ie)

## How to use it

1. Download `sp4stitcher.ps1`.
2. Open PowerShell in the folder it's in, and run:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\sp4stitcher.ps1
   ```
3. Click **Yes** when Windows asks for admin rights.
4. Pick your Windows ISO, then choose where to save the new one.
5. Wait for "Done. Your new ISO is ready." Mine took about 10 minutes.
6. Copy the new ISO to a Ventoy USB, or write it to a USB with Rufus.
7. With the Surface off, hold **Volume Down**, press and release **Power**, and let go of Volume Down at the logo.

To skip the file windows, pass both paths:

```powershell
powershell -ExecutionPolicy Bypass -File .\sp4stitcher.ps1 -Iso C:\in.iso -Out E:\out.iso
```

After Windows is installed, run `SurfacePro4.msi`, which the script saves next to the new ISO. It installs the firmware updates that the script leaves out. Keep the charger plugged in while it does.

## How it works

A Windows ISO holds two separate copies of Windows, and drivers in one don't help the other:

| File | What it is | What the script adds |
|---|---|---|
| `boot.wim` | Runs the setup screens | Chipset, touch, keyboard, mouse, and USB drivers |
| `install.wim` | The Windows that gets installed | Every driver except firmware |

The script copies the files out of the ISO, adds the drivers with DISM, builds a new ISO, and then checks that both images were written correctly.

It downloads two things, both from Microsoft, and verifies them before using them:

- The [Surface Pro 4 driver package](https://www.microsoft.com/en-us/download/details.aspx?id=49498), checked by its digital signature
- `oscdimg`, the tool that builds the ISO, checked against the SHA-256 hash in Microsoft's winget manifest

Both are kept in `C:\sp4`, so later runs don't download them again. Your original ISO is never changed, and temporary files are deleted at the end.

## Tested with

- Surface Pro 4 with a Type Cover
- tiny11 (Windows 11 Pro), booted from Ventoy
- ISO built on a Windows 10 PC

On the setup screens, the keyboard, trackpad, and touch all worked, and setup could see the internal drive. I then installed Windows from that ISO. At the desktop, Wi-Fi was already working.

**The finished desktop:**

![The finished Windows 11 desktop on the Surface Pro 4](images/desktop.jpg)

**Wi-Fi connected:**

![Windows connected to Wi-Fi, with the network names covered](images/wifi.jpg)

![The Start menu open on the Surface](images/start-menu.jpg)

## Good to know

- **It's only for the Surface Pro 4.** Other Surface models need their own drivers.
- **Tiny11 Core probably won't work,** because it removes the parts of Windows needed to add drivers.
- **The graphics driver isn't added to setup,** since input works without it. The installed Windows does get it.
- **I don't know which driver fixes the input.** The script adds the whole set of input-related ones.
- **If a run fails, you start over.** The next run deletes anything the last one left behind.

If it stops, open an issue with the red text and the lines under it.

## Credits

- [tiny11builder](https://github.com/ntdevlabs/tiny11builder) by NTDEV, where the ISO build command comes from
- Written with help from Claude, and tested by me on real hardware

This project isn't affiliated with Microsoft. No Windows files or drivers are included in this repo.
