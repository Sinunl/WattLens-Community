# Interact only with the tested CLI, in its own temporary pseudoterminal.
import os,pty,termios,select,subprocess,sys,time
master,slave=pty.openpty()
attrs=termios.tcgetattr(slave)
proc=subprocess.Popen([sys.argv[1],'--dashboard'],stdin=slave,stdout=slave,stderr=slave)
def wait_for(*parts):
 end=time.monotonic()+4.5
 result=b''
 while time.monotonic()<end:
  if select.select([master],[],[],0.1)[0]:
   result+=os.read(master,64000)
   body=result.decode('utf-8',errors='replace')
   if all(s in body for s in parts):
    print('TTY OK',' '.join(parts))
    return
 raise RuntimeError(str(parts)+' '+repr(result.decode('utf-8',errors='replace')[:140]))
try:
 wait_for('概览','MagSafe')
 os.write(master,b'\t')
 wait_for('协商','PDO','RDO')
 os.write(master,b'\t')
 wait_for('电池净功率','接口功率')
 os.write(master,b'\x1b[B')
 wait_for('▶ USB-C 1')
 os.write(master,b'\x1b[A')
 wait_for('▶ MagSafe')
 os.write(master,b'q')
 assert proc.wait(timeout=4)==0
 restored=termios.tcgetattr(slave)
 restored[3] &= ~termios.PENDIN
 attrs[3] &= ~termios.PENDIN
 assert restored==attrs
 print('q + tty restore OK')
finally:
 if proc.poll() is None:proc.terminate()
 os.close(master);os.close(slave)
