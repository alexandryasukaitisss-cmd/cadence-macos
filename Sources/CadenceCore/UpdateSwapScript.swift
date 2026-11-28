import Foundation

/// Pure shell generator for the update swap, kept in Core so its rollback branches are testable.
/// `UPDATE_OPEN_BIN` / `UPDATE_DITTO_BIN` exist only for failure injection in tests.
public enum UpdateSwapScript {
    public static func make(
        oldPID: Int32,
        newApp: String,
        targetApp: String,
        backupApp: String,
        stagingDir: String
    ) -> String {
        """
        #!/bin/sh
        OLD_PID="\(oldPID)"
        NEW_APP=\(quote(newApp))
        TARGET_APP=\(quote(targetApp))
        BACKUP_APP=\(quote(backupApp))
        STAGING_DIR=\(quote(stagingDir))
        OPEN_BIN="${UPDATE_OPEN_BIN:-/usr/bin/open}"
        DITTO_BIN="${UPDATE_DITTO_BIN:-/usr/bin/ditto}"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null && [ "$i" -lt 40 ]; do
          sleep 0.1
          i=$((i + 1))
        done
        if kill -0 "$OLD_PID" 2>/dev/null; then
          kill -TERM "$OLD_PID" 2>/dev/null || true
          j=0
          while kill -0 "$OLD_PID" 2>/dev/null && [ "$j" -lt 20 ]; do
            sleep 0.1
            j=$((j + 1))
          done
        fi
        if kill -0 "$OLD_PID" 2>/dev/null; then
          kill -KILL "$OLD_PID" 2>/dev/null || true
          sleep 0.2
        fi

        rm -rf "$BACKUP_APP" || exit 1
        if [ -d "$TARGET_APP" ]; then
          mv "$TARGET_APP" "$BACKUP_APP" || exit 1
        fi

        if "$DITTO_BIN" "$NEW_APP" "$TARGET_APP"; then
          /usr/bin/xattr -cr "$TARGET_APP" >/dev/null 2>&1 || /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" >/dev/null 2>&1 || true
          if "$OPEN_BIN" -n "$TARGET_APP" || "$OPEN_BIN" "$TARGET_APP"; then
            rm -rf "$BACKUP_APP"
            rm -rf "$STAGING_DIR"
          else
            rm -rf "$TARGET_APP" || exit 1
            if [ -d "$BACKUP_APP" ]; then
              mv "$BACKUP_APP" "$TARGET_APP" && "$OPEN_BIN" "$TARGET_APP"
            fi
            exit 1
          fi
        else
          # ditto can leave a partial bundle behind; moving the backup onto that path would nest it.
          rm -rf "$TARGET_APP" || exit 1
          if [ -d "$BACKUP_APP" ]; then
            mv "$BACKUP_APP" "$TARGET_APP" && "$OPEN_BIN" "$TARGET_APP"
          fi
          exit 1
        fi
        """
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
