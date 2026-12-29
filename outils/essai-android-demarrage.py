"""Ouvre l'application à froid 30 fois après avoir tout effacé. Si elle reste bloquée : relevé des fils, de la charge et du journal complet."""
import subprocess, time
P = "fr.fwi360.monphotobooth"


def adb(*a, t=30):
    try: return subprocess.run(["adb", *a], capture_output=True, text=True, timeout=t, errors="replace").stdout
    except subprocess.TimeoutExpired: return "DELAI DEPASSE"


adb("root"); time.sleep(4); adb("wait-for-device"); rate = 0; durees = []
for k in range(30):
    if k % 3 == 0: adb("shell", "monkey", "-p", "com.android.settings", "1"); time.sleep(1)
    adb("shell", "pm", "clear", P); adb("shell", "logcat", "-c"); t = time.time(); r = adb("shell", "am", "start", "-W", "-n", P + "/.MainActivity"); d = time.time() - t; durees.append(d)
    if "Status: ok" in r and d < 20: continue
    rate += 1; pid = adb("shell", "pidof", P).strip(); print(f"ECHEC ouverture {k + 1} : {d:.0f} s, processus « {pid} »", r[-300:], flush=True)
    with open(f"vues/bloque{k + 1}.txt", "w") as f:
        if pid: adb("shell", "kill", "-3", pid.split()[0]); time.sleep(4); f.write(adb("shell", "cat /data/anr/* | tail -c 60000") + "\n=====\n")
        for c in ("top -b -n 1 | head -25", "dumpsys window | grep -E 'mCurrentFocus|mFocusedApp'", "dumpsys activity activities | grep -A12 ResumedActivity", "logcat -d | tail -700"): f.write(f"\n== {c}\n" + adb("shell", c))
print(f"{30 - rate} ouvertures sur 30, la plus longue {max(durees):.1f} s, moyenne {sum(durees) / 30:.1f} s")
print("FIN" if rate == 0 else "ARRET")
