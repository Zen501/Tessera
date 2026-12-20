# Security

Tessera can move windows and hear shortcuts, so problems here matter. Please report them privately: on this project's GitHub page, choose Security > Report a vulnerability. Don't open a public issue.

Good to know before you report:

- The lock screen is a window, not Apple's. The README says what that means.
- The command line socket can be used by any program you run as yourself. It refuses `exec`, and while the screen is locked it only answers `version`.
- Updates come from this project's GitHub releases. Tessera checks the size, GitHub's checksum, the app's identity and its signature. Without a Developer ID certificate that doesn't protect against somebody who can publish releases here.
