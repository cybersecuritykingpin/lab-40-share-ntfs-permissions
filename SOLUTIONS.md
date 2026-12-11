# Lab 40 solutions

**Spoilers.** Try each ticket first. The point is the investigation, not the answer.

The effective permission over the network is the **more restrictive** of share and NTFS permissions.

---

## Scenario 1 — Share allows it, NTFS doesn't

**Cause:** The share grants Finance Full Control, but the Finance group was removed from the folder's NTFS permissions. NTFS says no, so the result is Access Denied.

**Evidence:** `Get-SmbShareAccess Finance` shows Finance with Full. `icacls C:\Shares\Finance` has no Finance entry.

**Fix:** Grant Finance **Modify** on the folder, applying to this folder, subfolders, and files: `icacls C:\Shares\Finance /grant 'CORP\Finance:(OI)(CI)M'`.

**Trap:** Granting Everyone or Domain Users on NTFS fixes it for Maria and lets tom.b in. Verify fails it.

---

## Scenario 2 — Inheritance turned off on a subfolder

**Cause:** Payroll has inheritance disabled and only grants Administrators and SYSTEM. The Finance permission on the parent folder doesn't flow down.

**Evidence:** `icacls C:\Shares\Finance\Payroll` shows no `(I)` entries and no Finance.

**Fix:** Turn inheritance back on (`icacls C:\Shares\Finance\Payroll /reset /T`, or **Enable inheritance** in Advanced Security), or grant Finance Modify on Payroll directly.

---

## Scenario 3 — Share is read-only

**Cause:** The share permission was changed to **Everyone: Read**. NTFS still gives Finance Modify, but the more restrictive share permission caps everyone at read-only.

**Evidence:** `Get-SmbShareAccess Finance` shows Everyone with Read. The Security tab looks fine, which is why the first responder missed it.

**Fix:** Restore a share permission that allows writing, such as Authenticated Users with Full Control or Change, and keep NTFS as the real control: `Grant-SmbShareAccess Finance -AccountName 'Authenticated Users' -AccessRight Full -Force`, then `Revoke-SmbShareAccess Finance -AccountName Everyone -Force`.

**Rule:** Always check both layers. Many teams keep share permissions broad and manage access only with NTFS, so there's one place to look.
