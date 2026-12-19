"""Start the SLM-control app WITH a small command port for MATLAB.

The user, 16 Dec 2026: "I have slm control on computer. build a similar
matlab program that takes a scan of gold bead and change parameters offset x
and y and tries to find the best offset values to view the donut".

MATLAB (R2021b/R2022b) cannot load the app's Python 3.12, so MATLAB talks to
the running app through a local TCP port instead. This file starts the normal
app (C:/WC/SLM-control/src/main.py, unchanged; nothing is written into that
folder) and adds the port to its main window. Masks are built and sent exactly
as the app's own Donut Optimization does it:
    mask = vortex_window.build_mask(x_mm, y_mm)
    control_window.send_mask_to_slot(mask, slot)   # write + display the slot
and the reply is sent only after the SLM worker reports "Display switched to
slot N." (or its error).

Run it INSTEAD of main.py (close the app first: only one program may hold
the SLM):
    C:/WC/SLM-control/.venv/Scripts/python.exe C:/lab/NV_LAB/src/Physical/SLM/slm_remote_launcher.py
Then connect the SLM in the app as usual.

Commands (one line each, answers start with OK or ERR):
    PING            -> OK SLM remote ready
    GET             -> OK <x_mm> <y_mm> <slot> <connected 0/1>
    SET <x> <y> [slot]
                    -> OK <x_mm> <y_mm> <slot>   once the SLM shows the mask
The port listens on 127.0.0.1 only (default 5560; --port to change it).
"""
from __future__ import annotations

import argparse
import math
import sys
from pathlib import Path

from PySide6 import QtCore, QtNetwork

DEFAULT_SLM_ROOT = Path(r"C:\WC\SLM-control")
DEFAULT_PORT = 5560
CONFIRM_TIMEOUT_MS = 15000      # the SLM must confirm a new mask within 15 s
MAX_OFFSET_MM = 50.0


class SlmRemoteServer(QtCore.QObject):
    """A line-based TCP command port inside the app (runs in the GUI thread)."""

    def __init__(self, control, vortex, port: int = DEFAULT_PORT, parent=None):
        super().__init__(parent)
        self._control = control
        self._vortex = vortex
        self._buffers: dict = {}
        self._pending = None            # (socket, x, y, slot) while a SET waits
        self._timer = QtCore.QTimer(self)
        self._timer.setSingleShot(True)
        self._timer.timeout.connect(self._on_timeout)
        self._server = QtNetwork.QTcpServer(self)
        self._server.newConnection.connect(self._on_new_connection)
        worker = control.slm_worker
        worker.status.connect(self._on_worker_status)
        worker.failed.connect(self._on_worker_failed)
        self.port = port
        self.listening = self._server.listen(QtNetwork.QHostAddress.LocalHost, port)
        if self.listening:
            self._log(f"MATLAB remote: listening on 127.0.0.1:{port}")
        else:
            self._log(f"MATLAB remote: could NOT listen on port {port}: {self._server.errorString()}",
                      error=True)

    # ---------------- connections ----------------
    def _on_new_connection(self) -> None:
        while self._server.hasPendingConnections():
            sock = self._server.nextPendingConnection()
            self._buffers[sock] = b""
            sock.readyRead.connect(lambda s=sock: self._on_ready_read(s))
            sock.disconnected.connect(lambda s=sock: self._on_disconnected(s))

    def _on_disconnected(self, sock) -> None:
        self._buffers.pop(sock, None)
        if self._pending is not None and self._pending[0] is sock:
            self._pending = None
            self._timer.stop()
        sock.deleteLater()

    def _on_ready_read(self, sock) -> None:
        self._buffers[sock] = self._buffers.get(sock, b"") + bytes(sock.readAll())
        while b"\n" in self._buffers[sock]:
            line, rest = self._buffers[sock].split(b"\n", 1)
            self._buffers[sock] = rest
            text = line.decode("ascii", errors="replace").strip()
            if text:
                self._handle(sock, text)

    @staticmethod
    def _reply(sock, text: str) -> None:
        if sock is not None and sock.state() == QtNetwork.QAbstractSocket.ConnectedState:
            sock.write((text + "\n").encode("ascii", errors="replace"))
            sock.flush()

    # ---------------- commands ----------------
    def _handle(self, sock, text: str) -> None:
        parts = text.split()
        cmd = parts[0].upper()
        try:
            if cmd == "PING":
                self._reply(sock, "OK SLM remote ready")
            elif cmd == "GET":
                x, y = self._vortex.get_offsets_mm()
                slot = int(self._vortex.spin_slot.value())
                conn = 1 if getattr(self._control, "_slm_connected", False) else 0
                self._reply(sock, f"OK {x:.6f} {y:.6f} {slot} {conn}")
            elif cmd == "SET":
                self._set(sock, parts[1:])
            else:
                self._reply(sock, f"ERR unknown command '{parts[0]}' (PING, GET, SET x y [slot])")
        except Exception as exc:     # never let a bad line stop the app
            self._reply(sock, f"ERR {type(exc).__name__}: {exc}")

    def _set(self, sock, args) -> None:
        if self._pending is not None:
            self._reply(sock, "ERR busy: the last mask is not confirmed yet")
            return
        if len(args) not in (2, 3):
            self._reply(sock, "ERR use: SET x_mm y_mm [slot]")
            return
        x, y = float(args[0]), float(args[1])
        if not (math.isfinite(x) and math.isfinite(y)) or abs(x) > MAX_OFFSET_MM or abs(y) > MAX_OFFSET_MM:
            self._reply(sock, f"ERR offsets must be finite and within +-{MAX_OFFSET_MM:g} mm")
            return
        slot = int(args[2]) if len(args) == 3 else int(self._vortex.spin_slot.value())
        if not 0 <= slot <= 15:
            self._reply(sock, f"ERR slot {slot}: must be 0..15 (set the Vortex Generator slot)")
            return
        if not getattr(self._control, "_slm_connected", False):
            self._reply(sock, "ERR the SLM is not connected (press Connect SLM in the app)")
            return
        mask = self._vortex.build_mask(x, y)            # same as the app's donut optimizer
        self._vortex.set_offsets_mm(x, y)               # the window shows what is on the SLM
        self._pending = (sock, x, y, slot)
        if not self._control.send_mask_to_slot(mask, slot):
            self._pending = None
            self._reply(sock, "ERR the app refused the mask (see its log)")
            return
        self._timer.start(CONFIRM_TIMEOUT_MS)
        self._log(f"MATLAB remote: offsets x {x:.4f} mm, y {y:.4f} mm -> slot {slot}")

    # ---------------- the SLM worker's answers ----------------
    @QtCore.Slot(str)
    def _on_worker_status(self, text: str) -> None:
        if self._pending is None:
            return
        sock, x, y, slot = self._pending
        if str(text).startswith(f"Display switched to slot {slot}"):
            self._pending = None
            self._timer.stop()
            self._reply(sock, f"OK {x:.6f} {y:.6f} {slot}")

    @QtCore.Slot(str)
    def _on_worker_failed(self, text: str) -> None:
        if self._pending is None:
            return
        sock = self._pending[0]
        self._pending = None
        self._timer.stop()
        self._reply(sock, "ERR SLM: " + " ".join(str(text).split()))

    def _on_timeout(self) -> None:
        if self._pending is None:
            return
        sock = self._pending[0]
        self._pending = None
        self._reply(sock, f"ERR timeout: the SLM did not confirm the mask in {CONFIRM_TIMEOUT_MS // 1000} s")

    def _log(self, text: str, error: bool = False) -> None:
        print(text, flush=True)
        fn = getattr(self._control, "_append_error" if error else "_append_log", None)
        if callable(fn):
            try:
                fn(text)
            except Exception:
                pass


def main() -> int:
    ap = argparse.ArgumentParser(description="SLM-control with a command port for MATLAB")
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--slm-root", default=str(DEFAULT_SLM_ROOT))
    args, rest = ap.parse_known_args()
    src = Path(args.slm_root) / "src"
    if not (src / "main.py").is_file():
        print(f"SLM-control not found: {src / 'main.py'}", file=sys.stderr)
        return 1
    sys.path.insert(0, str(src))
    sys.argv = [str(src / "main.py")] + rest
    import main as slm_main          # the app's own entry point, unchanged

    base = slm_main.SlmControlWindow

    class RemoteSlmControlWindow(base):
        """The app's main window plus the MATLAB command port."""

        def __init__(self, store, params_window, vortex_window, camera_window, *a, **k):
            super().__init__(store, params_window, vortex_window, camera_window, *a, **k)
            self.matlab_remote = SlmRemoteServer(self, vortex_window, args.port, parent=self)

    slm_main.SlmControlWindow = RemoteSlmControlWindow   # main() builds this one
    return slm_main.main()


if __name__ == "__main__":
    raise SystemExit(main())
