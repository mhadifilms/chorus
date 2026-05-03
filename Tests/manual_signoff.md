# Manual Signoff

Hardware-gated tests from `02_TASK_DETAILS.md §EDGE_CASES` that require
physical devices or system-level events. Each line is initialed + dated by the
user after a successful run.

**Prerequisites**
- SIP disabled (`csrutil status` → "disabled"). See README.
- Driver installed with `sudo ./Scripts/install.sh`. Installer verifies
  coreaudiod picked it up; if not, it points at the AMFI/SIP fix.
- Chorus.app launched; menu-bar icon visible; popover shows
  `Driver loaded` (no orange banner).

| EC | Test | Initials | Date |
|---|---|---|---|
| EC-01 | AirPod removed from ear → audio continues on the surviving target. Returned AirPod re-joins within 1 s. | | |
| EC-02 | Same as EC-01, but both ears out then both back: single re-add, no extra churn. | | |
| EC-03 | Unpair AirPods in System Settings → Bluetooth while session active. Device disappears from Chorus menu. | | |
| EC-06 | Start a Zoom/FaceTime/Teams call while session contains AirPods. Chorus shows HFP warning and drops the target instead of garbling audio. | | |
| EC-09 | Sleep + wake with active session. Session resumes audio within 2 s of wake. | | |
| EC-10 | Post-wake BT not ready (AirPods reconnect after a delay). Chorus retries within the exponential backoff window and re-adds once the rate is valid. | | |
| EC-11 | Press F11 / F12 (system media keys) with session active. All targets scale together. | | |
| EC-13 | Quit Chorus, then in System Settings → Sound select "Chorus". Playback produces silence (no targets). Reopen Chorus and the menu offers to reconfigure. | | |

Notes:

- The user runs these manually after Phase 5 or Phase 6 is otherwise green.
- Leave the initials column blank when not applicable (missing hardware). Explain in a comment.
