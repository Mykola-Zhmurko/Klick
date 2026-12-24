---
name: klick-permissions
description: Explain and fix Klick's macOS permissions (System & App Protection Override, Full Access vs chosen apps, Screen Recording, Accessibility) and the prompt that asks for every app.
---

# Klick permissions

Use this when the user asks how to let Klick click, type, or control other apps, sees the macOS prompt "Allow Klick to temporarily control <app>?", or asks why "Control other apps" / "Clicking and typing in other apps" in Klick Settings > System is not green.

## Where the list lives

- macOS 27.3 and later: System Settings > Privacy & Security > System & App Protection Override. The Accessibility list on the same page is only for assistive tools; Screen Recording has its own entry.
- macOS 27.0 to 27.2: the list is called Device Control and Data Access.
- macOS 26 and earlier: Accessibility.

## Allow every app (recommended for Klick)

1. Open System Settings > Privacy & Security > System & App Protection Override.
2. Click + under the list and pick Klick. It shows under Recently Requested right after Klick asked for the permission; otherwise choose it from Applications. Dragging an icon into the list does nothing on 27.3.
3. Click Override System Protections (beta builds call it Bypass System Protections), confirm all five items, click Allow System & App Protection Override and enter the Mac password.
4. Quit Klick with Option Command Q and reopen it — a grant made while Klick is running only takes effect after a relaunch.
5. Klick Settings > System > Control other apps now reads "Full Access" with a green check.

## Allow only chosen apps

- In the same dialog choose Choose Apps, tick the apps Klick may control, and set each one to At Any Time. Ask First makes macOS ask "Allow Klick to temporarily control <app>?" each time; "Allow Until Tomorrow" lasts 24 hours.
- Klick Settings lists the apps it has been allowed to control under Control other apps ("Chosen apps: ...").
- Apps that need the mouse and keyboard everywhere (clicking and typing in any app, window tools, dictation helpers) need Override System Protections; with Choose Apps they can silently do nothing.

## Clicking or typing does nothing in an app

1. Check "Let Klick click and type for me" is on in Klick Settings > Basic.
2. Check Screen Recording and Accessibility are allowed for Klick in Privacy & Security as well.
3. In the System & App Protection Override list, that app must be set to At Any Time, or Klick must have full access.
4. If Klick is listed but still does nothing: remove it with −, add this copy again with +, then quit Klick with Option Command Q and reopen.

## What the settings status means

- "Full Access": Klick may control every app. Nothing else to set up.
- "Chosen apps: ...": Klick may only control the listed apps; set other apps to At Any Time in the list.
- Yellow "Needs approval": press Request, then add Klick with + in the list.
- Yellow "Needs Control other apps, Accessibility and Screen Recording": one of the three permissions is missing.
