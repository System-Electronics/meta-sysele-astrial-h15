#!/usr/bin/env python3
"""
TFTP server for writing an Astrial H15 from a Windows PC.

It serves named files taken from anywhere on disk, so the image keeps its
versioned name and is not copied: the board asks for
core-image-hailo-dev-astrial-h15.wic, the server answers with the file you map
to that name. Normally started by astrial_h15_tftp_windows.ps1.

Requires the tftpy package.

Usage:
    python tftp_server_windows.py --ip 10.0.0.2 \\
        --serve core-image-hailo-dev-astrial-h15.wic=C:\\path\\to\\image.wic

    --ip ADDRESS     address of the PC on the board network (default 10.0.0.2): the answers come from it
    --port PORT      UDP port (default 69)
    --serve NAME=PATH  file offered under NAME; can be given more than once
"""

import argparse
import logging
import os
import sys
import tempfile
import time

try:
    from tftpy import TftpServer
    from tftpy.TftpContexts import TftpContext
except ImportError:
    sys.exit("The tftpy module is missing. Install it with: pip install tftpy")


def no_connreset(sock):
    """Windows turns the ICMP "port unreachable" of a client that vanished (a
    board that resets in the middle of a transfer) into ConnectionResetError
    on the next recvfrom, which tftpy does not catch and the server would die.
    Ask Windows not to. Python does not expose SIO_UDP_CONNRESET, so it goes
    through WSAIoctl directly."""
    if os.name != "nt":
        return
    import ctypes

    flag = ctypes.c_ulong(0)
    returned = ctypes.c_ulong(0)
    ctypes.windll.ws2_32.WSAIoctl(
        ctypes.c_size_t(sock.fileno()), 0x9800000C, ctypes.byref(flag), 4,
        None, 0, ctypes.byref(returned), None, None)


def bind_transfers(local_ip):
    """tftpy answers each transfer from a socket that is not bound, and the
    operating system picks the source address. When the PC has more than one
    address on the card, that may be one the board cannot reach (the busybox
    tftp of the update image connects to the address the answer comes from).
    Bind every transfer socket to the address of the board network."""
    original = TftpContext.__init__

    def bound(self, *args, **kwargs):
        kwargs.setdefault("localip", local_ip)
        original(self, *args, **kwargs)
        no_connreset(self.sock)

    TftpContext.__init__ = bound


class Served:
    """The open file, with a progress line on the console."""

    def __init__(self, name, path):
        self.name = name
        self.file = open(path, "rb")
        self.total = os.fstat(self.file.fileno()).st_size
        self.sent = 0
        self.start = time.time()
        self.last = 0.0

    def read(self, size=-1):
        data = self.file.read(size)
        self.sent += len(data)
        now = time.time()
        if now - self.last >= 1 or self.sent >= self.total:
            self.last = now
            self.report()
        return data

    def report(self):
        elapsed = max(time.time() - self.start, 0.001)
        percent = 100 * self.sent / self.total if self.total else 100
        print("\r  %s: %5.1f%%  %.0f of %.0f MiB  %.1f MiB/s   "
              % (self.name, percent, self.sent / 2**20, self.total / 2**20,
                 self.sent / 2**20 / elapsed), end="", flush=True)

    def seek(self, offset, whence=0):
        return self.file.seek(offset, whence)

    def fileno(self):
        return self.file.fileno()

    def tell(self):
        return self.file.tell()

    @property
    def closed(self):
        return self.file.closed

    def close(self):
        if self.file.closed:
            return
        if self.sent >= self.total:
            print("\n  %s: sent" % self.name, flush=True)
        else:
            print("\n  %s: stopped at %.1f%%" % (self.name, 100 * self.sent / self.total), flush=True)
        self.file.close()


def main():
    parser = argparse.ArgumentParser(description="TFTP server for the Astrial H15")
    parser.add_argument("--ip", default="10.0.0.2")
    parser.add_argument("--port", type=int, default=69)
    parser.add_argument("--serve", action="append", default=[], metavar="NAME=PATH")
    args = parser.parse_args()

    files = {}
    for item in args.serve:
        name, sep, path = item.partition("=")
        if not sep or not name or not os.path.isfile(path):
            sys.exit("Cannot serve %r: use NAME=PATH with an existing file" % item)
        files[name] = path
    if not files:
        sys.exit("Nothing to serve: add --serve NAME=PATH")

    # tftpy logs a refused request as a fatal exception: the lookup above already says it.
    logging.getLogger("tftpy").setLevel(logging.CRITICAL)
    bind_transfers(args.ip)

    def lookup(requested, raddress=None, rport=None):
        name = requested.replace("\\", "/").lstrip("/")
        if name not in files:
            print("  Refused %r from %s: not offered" % (requested, raddress), flush=True)
            return None
        print("  %s asks for %s" % (raddress, name), flush=True)
        return Served(name, files[name])

    print("Astrial H15 TFTP server")
    for name, path in files.items():
        print("  %s  <-  %s (%.0f MiB)" % (name, path, os.path.getsize(path) / 2**20))
    print("Listening on %s:%d. Stop with Ctrl+C." % (args.ip, args.port), flush=True)

    # An empty folder as root: every request goes to the lookup above.
    with tempfile.TemporaryDirectory() as root:
        # No file locking: the files are only read, and a lock over a network path is a risk.
        server = TftpServer(root, dyn_file_func=lookup, flock=False)
        try:
            server.listen("0.0.0.0", args.port)
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
