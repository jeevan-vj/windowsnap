# Test Accessibility setup at launch and from the menu bar

Use `WindowSnap.app` signed with Developer ID on each supported macOS version starting with macOS 13. Start in a fresh test account without Accessibility access for WindowSnap. Throughout setup, confirm WindowSnap never requests Screen Recording or Input Monitoring.

## Check the welcome window and retry

Before granting access, test both ways to dismiss setup:

1. Focus another app and launch WindowSnap. Confirm **Welcome to WindowSnap** appears in front on the current Space before any permission prompt.
2. Check for **Setup needed**, **Open Accessibility Settings** and **Not Now**. Choose **Not Now**. Confirm the window closes without opening Settings or quitting WindowSnap.
3. Choose **Set Up Accessibility…** from the WindowSnap menu. In the welcome window, press Return to activate **Open Accessibility Settings**.
4. Confirm the welcome window hides and System Settings opens directly to **Privacy & Security > Accessibility**. macOS should show no initial Accessibility request dialog.
5. Check that a helper floats beside Settings with an animated, draggable WindowSnap icon. Cancel the helper and confirm it closes.
6. Choose **Set Up Accessibility…** again and click **Open Accessibility Settings**. Confirm the helper returns.

Repeat on a small screen. Check that the helper stays onscreen and leaves the list and controls accessible. With **Reduce Motion** on, confirm the icon remains draggable without the motion cue.

## Verify that macOS grants access

WindowSnap polls macOS for Accessibility access while the helper is visible. Keep Settings in front during these checks:

1. Drag the WindowSnap icon onto the Accessibility list. If dragging fails, click **+** and select `WindowSnap.app`. If WindowSnap already appears in the list, use its toggle instead of adding it again.
2. Confirm the drop alone never triggers success. While access is off, the helper should stay open without a green check.
3. Turn on WindowSnap if needed. macOS may ask you to authenticate after you drop the icon or enable access.
4. Once macOS grants access, confirm the helper shows a green check and closes automatically. You shouldn’t need to switch apps or click **Finish Setup**.
5. Confirm the WindowSnap menu no longer shows **Set Up Accessibility…**. Relaunch WindowSnap and confirm neither the welcome window nor the helper appears.
