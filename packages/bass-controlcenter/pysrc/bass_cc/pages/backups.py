from __future__ import annotations

from PySide6.QtWidgets import QFileDialog, QLabel, QPushButton

from ..bg import call_async, run_process, start_detached
from .base import Page


class BackupsPage(Page):
    title = "Backups"
    icon = "bass-backup"

    def __init__(self, client, parent=None):
        super().__init__(client, parent)
        self.info = QLabel("")
        self.info.setWordWrap(True)
        self.run_btn = QPushButton("Back up now")
        self.set_btn = QPushButton("Set destination...")
        for w in (self.info, self.run_btn, self.set_btn, self.status):
            self.lay.addWidget(w)
        self.finish_layout()
        self.run_btn.clicked.connect(self.run_backup)
        self.set_btn.clicked.connect(self.set_destination)
        self._proc = None

    def refresh(self):
        def done(st, err):
            if err or st is None:
                self.info.setText(f"Could not read backup status: {err}")
                return
            lines = []
            if not st.configured:
                lines.append("No backup destination yet. You can set one any time.")
            else:
                lines.append("Destination: " + ("available" if st.available else "not available (drive not plugged in?)"))
                lines.append(f"Last success: {st.last_success} ({st.days_since} days ago)" if st.last_success
                             else "Last success: never")
            if st.warn:
                lines.append("Warning: no recent backup (more than 14 days).")
            self.info.setText("\n".join(lines))
            self.run_btn.setEnabled(st.configured)
        call_async(self.client.backup_status, done, self)

    def run_backup(self):
        self.run_btn.setEnabled(False)
        self.say("Backing up...")

        def done(code, out):
            self.say((out.strip() or "Done.") if code == 0 else "Backup did not finish.")
            self.refresh()
        self._proc = run_process(self.client.argv("backup", "run"), done, self)

    def set_destination(self):
        d = QFileDialog.getExistingDirectory(self, "Choose the backup folder or drive")
        if d:
            # The password is printed by this command: show it only in Konsole.
            start_detached(self.client.terminal_argv("bass", "backup", "set", d))
            self.say("Konsole opened. Write down the backup password it shows.")
