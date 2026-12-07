import sys
path, task, spec = sys.argv[1:4]
s = open(path).read()
s = s.replace("{TASK}", task, 1).replace("{FIRSTMATE_SPEC}", spec, 1)
open(path, "w").write(s)
