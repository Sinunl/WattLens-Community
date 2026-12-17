"""Sequential runs using optimized native test executables on the same Mac."""
import argparse
import json
from pathlib import Path
import statistics
import subprocess
import sys

scenes=('menu','disk-closed','overview','temperature','ports')
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('baseline',type=Path)
parser.add_argument('candidate',type=Path)
parser.add_argument('out',type=Path)
parser.add_argument('--smoke',action='store_true',help='10s of collection per case. No performance conclusion.')
parser.add_argument('--scene',choices=scenes)
parser.add_argument('--rounds',type=int)
opts=parser.parse_args()
warm,seconds,rounds=(6,10,1) if opts.smoke else (120,600,3)
if opts.rounds is not None:
    if not 1<=opts.rounds<=20:parser.error('rounds 1 through 20')
    rounds=opts.rounds
suite=[opts.scene] if opts.scene else scenes
executables=[('baseline',opts.baseline.resolve(strict=True)),('candidate',opts.candidate.resolve(strict=True))]
data=[]
opts.out.parent.mkdir(parents=True,exist_ok=True)
with opts.out.open('x') as f:
    for repeat in range(rounds):
        for index,scene in enumerate(suite):
            for label,exe in executables[::(-1 if (repeat+index)%2 else 1)]:
                print('Start',repeat+1,scene,label,flush=True)
                p=subprocess.run([exe,scene,str(warm),str(seconds)],timeout=seconds+warm+90,
                                 check=True,stdout=subprocess.PIPE,text=True)
                stats=json.loads(p.stdout.strip().splitlines()[-1])
                if stats['scene']!=scene or stats['errors'] or stats['visible']!=(scene not in ('menu','disk-closed')):
                    raise RuntimeError('Wrong scene, recording or background state')
                stats.update(round=repeat+1,version=label,smoke=opts.smoke)
                data.append(stats)
                f.write(json.dumps(stats,separators=(',',':'))+'\n')
                f.flush()
                print('CPU %.2f%%, intervals %s/%s'%(stats['cpuPercentOneCore'],stats['intervals'],stats['nominalIntervals']),flush=True)
print('Scene,version,cpuPercent,interruptWakeupsPerSecond,peakRSSMiB,writtenBytes,p95MainMs,shortfall,largestGap')
failed=False
for scene in suite:
    for label,_ in executables:
        group=[x for x in data if x['scene']==scene and x['version']==label]
        def mid(field):
            return round(statistics.median(x[field] for x in group),3)
        print(scene,label,mid('cpuPercentOneCore'),mid('interruptWakeupsPerSecond'),mid('peakRSSMiB'),
              mid('diskBytesWritten'),mid('mainActorP95ms'),sum(x['shortfall'] for x in group),
              max(x['maxGap'] or 0 for x in group),sep=',')
        for sample in group:
            if not sample['fastSource'] or not sample['intervals'] or sample['maxGap']>3 or sample['shortfall']>1:
                print('Review sample cadence:',scene,label,sample['round'],file=sys.stderr)
                failed=True
if failed:sys.exit(1)
