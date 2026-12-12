"""Hand Looking Glass's private SPICE channels directly to libvirt."""

import os
import socket
import subprocess
import sys
import tempfile

import libvirt


def main():
    with libvirt.open("qemu:///system") as connection:
        domain = connection.lookupByName("win11")
        if 'graphics type="spice"' not in domain.XMLDesc(0).replace("'", '"'):
            sys.exit("SPICE unavailable. Apply the upgrade, then power off and start win11.")

        with tempfile.TemporaryDirectory(dir=os.environ["XDG_RUNTIME_DIR"]) as work:
            path = f"{work}/spice"
            # B7 requires a mapping even when using only its SPICE display.
            mapping = f"{work}/shm"
            with open(mapping, "xb") as memory:
                memory.truncate(32 * 1024 * 1024)
            with socket.socket(socket.AF_UNIX) as listener:
                listener.bind(path)
                listener.listen()
                listener.settimeout(0.5)
                client = subprocess.Popen([
                    sys.argv[1], f"app:shmFile={mapping}", "app:allowDMA=no",
                    f"spice:host={path}", "spice:port=0",
                ])
                try:
                    while client.poll() is None:
                        try:
                            channel, _ = listener.accept()
                        except TimeoutError:
                            continue
                        with channel:
                            domain.openGraphics(0, channel.fileno(), libvirt.VIR_DOMAIN_OPEN_GRAPHICS_SKIPAUTH)
                    return client.returncode
                finally:
                    if client.poll() is None:
                        client.terminate()
                        client.wait()


if __name__ == "__main__":
    sys.exit(main())
