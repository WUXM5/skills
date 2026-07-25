---
name: create-urgent-reminder
description: Create and verify urgent alarms in Apple Reminders, ensuring the title, time, and urgent-alarm state are correct. Use when the user needs an attention-grabbing reminder or explicitly asks to set an urgent reminder. Works while the Mac is locked.
---

# Create Apple Urgent Reminders

Use `scripts/RKUrgent.app` to create a reminder, schedule it, enable its urgent alarm, and read it back for verification with one command. **Do not** use Computer Use, AppleScript, or UI automation. **Do not** misrepresent high priority, a flag, or a standard notification as an urgent alarm.

The urgent-alarm field is `REMReminderChangeItem.urgentAlarmContext.isUrgentStateEnabledForCurrentUser` in the private ReminderKit framework. Neither the AppleScript dictionary nor EventKit exposes it. The tool communicates directly with the persistent `remindd` daemon over XPC. It does not launch Reminders.app or depend on a graphical session, so it continues to work while the Mac is locked.

## Parse the Request

1. Extract the title, exact future time, notes, and optional list for each reminder.
2. Resolve relative times in the Mac's local time zone and use `--minutes N`. For absolute times, pass an ISO 8601 value with a UTC offset to `--due`.
3. Ask one brief question only when a future time cannot be inferred safely.
4. Use the default list when no list is specified. Process multiple reminders one at a time as independent transactions.
5. Keep reminders incomplete; completed reminders do not sound.

## Run Preflight Checks

`<skill-dir>` is the directory containing this `SKILL.md`.

If `scripts/RKUrgent.app` does not exist, build it first:

```bash
<skill-dir>/scripts/build.sh
```

Then probe capabilities without modifying any reminders:

```bash
<skill-dir>/scripts/RKUrgent.app/Contents/MacOS/RKUrgent doctor
```

Require `ok: true`, `tcc_full_access: true`, and `supports_urgent: true` for the target list.

**Authorization can be completed only while the Mac is unlocked.** The first `doctor` run displays the system Reminders permission prompt, which cannot appear on the lock screen. If `doctor` returns `remindd_unreachable`, access has not yet been granted. Ask the user to unlock the Mac and approve the request; do not bypass the prompt. Once granted, authorization persists and the tool can subsequently work while the Mac is locked.

## Create a Reminder

Relative time:

```bash
<skill-dir>/scripts/RKUrgent.app/Contents/MacOS/RKUrgent create \
  --title "<title>" --minutes <N> --notes "<notes>"
```

Absolute time:

```bash
<skill-dir>/scripts/RKUrgent.app/Contents/MacOS/RKUrgent create \
  --title "<title>" --due "<ISO-8601-with-offset>" --list "<list-name>"
```

Add `--notes` and `--list` only when the user provided those values or they were otherwise resolved. The command returns JSON containing `id`, `title`, `due`, `alarms`, `list`, `account`, and `urgent`.

After creation, the tool reads the reminder back from `remindd` by ID. `verified_urgent` is the actual read-back result, not an echo of the write request. **Treat `ok: true` together with `verified_urgent: true` as the only success criterion.** If either value is false, the operation failed.

An urgent alarm must have a trigger time. The tool rejects a request without `--due` or `--minutes` and returns `urgent_needs_time`.

## Other Subcommands

```bash
RKUrgent lists                                   # List reminder lists and urgent-alarm support
RKUrgent inspect --id "<id>"                     # Read back all fields, including urgent
RKUrgent set-urgent --id "<id>" [--off 1]        # Toggle the urgent alarm on an existing reminder
RKUrgent delete --id "<id>" --expected-title "<title>"
```

`delete` refuses to proceed when the title does not match. Deleted reminders go to Recently Deleted and can be recovered.

## Handle Failures

- If any step fails, delete only the ID returned by that attempt and include `--expected-title` as a guardrail. If deletion cannot be confirmed, report the possible orphaned record and do not retry automatically.
- `urgent_unsupported`: The account does not support urgent alarms. Choose a list with `supports_urgent: true`; do not fall back to a standard reminder and report success.
- `remindd_unreachable`: Reminders access is missing. Follow the preflight instructions above.
- Do not modify notifications, Focus modes, accounts, privacy controls, or system settings without separate authorization.

## Account for Cross-Device Delivery

`ok: true` proves only that the write succeeded on this Mac. It does not prove that another device received the reminder.

- **Only lists in an iCloud account sync to iPhone.** Local lists under On My Mac are never uploaded. `RKUrgent lists` shows the account for each list. When using `--list`, confirm that its `account` is iCloud.
- **A local alarm on the Mac does not require network access.** The persistent `remindd` daemon schedules it directly.
- **An offline iPhone cannot receive the reminder.** The record syncs after connectivity returns, but **it has not been verified whether an overdue reminder sounds retroactively when the phone reconnects**. Do not claim that it will. To verify, enable Airplane Mode on the phone, create an urgent reminder for two minutes later, wait until the trigger time passes, then disable Airplane Mode and observe whether the reminder appears silently or sounds.

## Report the Result

Report success only after receiving both `ok: true` and `verified_urgent: true`. For each reminder, report its title, full date and time with time zone, list, and `Urgent: enabled`. Distinguish between "created on the Mac with the urgent alarm enabled" and "alerted the user's phone." The tool cannot verify the latter, so do not make that claim.

## Maintain the Tool

ReminderKit is a private framework, and field names may change between major macOS releases. If the tool fails after an upgrade, dump the properties again and confirm that the field still exists:

```bash
python3 -c "
import ctypes,ctypes.util,re
objc=ctypes.CDLL(ctypes.util.find_library('objc'))
objc.objc_getClassList.restype=ctypes.c_int
objc.objc_getClassList.argtypes=[ctypes.POINTER(ctypes.c_void_p),ctypes.c_int]
objc.class_getName.restype=ctypes.c_char_p; objc.class_getName.argtypes=[ctypes.c_void_p]
objc.class_copyPropertyList.restype=ctypes.POINTER(ctypes.c_void_p)
objc.class_copyPropertyList.argtypes=[ctypes.c_void_p,ctypes.POINTER(ctypes.c_uint)]
objc.property_getName.restype=ctypes.c_char_p; objc.property_getName.argtypes=[ctypes.c_void_p]
ctypes.CDLL('/System/Library/PrivateFrameworks/ReminderKit.framework/ReminderKit')
n=objc.objc_getClassList(None,0); b=(ctypes.c_void_p*n)(); objc.objc_getClassList(b,n)
for i in range(n):
    try: nm=objc.class_getName(b[i]).decode()
    except: continue
    if not nm.startswith('REM'): continue
    c=ctypes.c_uint(0); pl=objc.class_copyPropertyList(b[i],ctypes.byref(c))
    for j in range(c.value):
        p=objc.property_getName(pl[j]).decode()
        if re.search('urgent',p,re.I): print(f'{nm}.{p}')
"
```

Preserve two known implementation constraints when modifying `rkurgent.m`: the tool must be packaged as an `.app` bundle because a plain command-line executable cannot obtain `kTCCServiceReminders` authorization (`requestFullAccess` silently returns `granted=0`, after which `remindd` reports `NSCocoaErrorDomain 4097`); and `REMReminder.title` and `notes` are `NSAttributedString` values, so treating them as `NSString` causes a crash. Use `titleAsString` and `notesAsString`.
