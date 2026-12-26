# Browses for five seconds through a pseudo terminal, so dns-sd does not buffer its output away.
import os, pty, select, subprocess, time

main, side = pty.openpty()
process = subprocess.Popen(["dns-sd", "-B", "_openfy._tcp", "local"], stdout=side, stderr=side)
end = time.time() + 5
while time.time() < end:
    if select.select([main], [], [], 0.5)[0]:
        for line in os.read(main, 4096).decode(errors="replace").splitlines():
            print("SONDA DNSSD", line)
process.kill()
