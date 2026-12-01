# Python reference of the Sample Harvester analysis (ported 1:1 to Swift).
import numpy as np, subprocess, json, sys
def decode(path):
    raw=subprocess.run(["ffmpeg","-loglevel","error","-i",path,"-f","f32le","-ac","2","-ar","44100","-"],capture_output=True).stdout
    x=np.frombuffer(raw,np.float32).reshape(-1,2); return x,44100
P=dict(maxLen=3.0,minLen=0.03,silenceDb=-45.0,tail=0.08,minPreGap=0.01,peakAbove=18.0)
def find_hits(mono,sr,p=P):
    hop=256; n=len(mono)//hop
    sq=(mono[:n*hop].astype(np.float64)**2).reshape(n,hop).sum(1)
    # centred 4-hop window RMS
    w=np.convolve(sq,np.ones(4),'same')/(4*hop)
    db=10*np.log10(w+1e-12)
    loud=db>p['silenceDb']
    runs=[];i=0
    while i<n:
        if loud[i]:
            j=i
            while j<n and loud[j]: j+=1
            runs.append([i,j]); i=j
        else: i+=1
    tailF=int(np.ceil(p['tail']*sr/hop))
    merged=[]
    for r in runs:
        if merged and r[0]-merged[-1][1]<tailF: merged[-1][1]=r[1]
        else: merged.append(r)
    hits=[];thr=10**(p['silenceDb']/20)
    for k,(a,b) in enumerate(merged):
        gapAfter=(merged[k+1][0] if k+1<len(merged) else n+tailF)-b   # end of file counts as silence
        gapBefore=a-(merged[k-1][1] if k>0 else -999)
        if gapAfter<tailF: continue
        if gapBefore*hop<p['minPreGap']*sr: continue
        s0=max(0,(a-2)*hop); seg=np.abs(mono[s0:b*hop])
        idx=np.nonzero(seg>thr)[0]
        if len(idx)==0: continue
        start=max(0,s0+idx[0]-int(0.002*sr))
        last=s0+idx[-1]
        end=min(len(mono),last+int(0.010*sr))
        L=(end-start)/sr
        if L<p['minLen'] or L>p['maxLen']: continue
        pk=20*np.log10(np.max(np.abs(mono[start:end]))+1e-12)
        if pk<p['silenceDb']+p['peakAbove']: continue
        hits.append(dict(start=start,end=end,peakDb=pk))
    return hits
def stft(x,sr,N=2048,H=512):
    if len(x)<N: x=np.pad(x,(0,N-len(x)))
    nf=1+(len(x)-N)//H; win=np.hanning(N)
    fr=np.stack([x[i*H:i*H+N]*win for i in range(nf)])
    return np.abs(np.fft.rfft(fr,axis=1))**2, np.fft.rfftfreq(N,1/sr)
def features(x,sr):
    f={}
    f['dur']=len(x)/sr
    S,fq=stft(x[:int(sr*1.5)],sr)
    e=S.sum(1)+1e-12; tot=e.sum()
    cen=(S*fq).sum(1)/e; f['centroid']=float((cen*e).sum()/tot)
    band=(fq>100)&(fq<16000); B=S[:,band]+1e-12
    flat=np.exp(np.log(B).mean(1))/B.mean(1); f['flatness']=float((flat*e).sum()/tot)
    f['low']=float(S[:,fq<150].sum()/tot); f['high']=float(S[:,fq>5000].sum()/tot)
    # envelope
    hop=int(sr*0.005); m=len(x)//hop
    env=np.sqrt((x[:m*hop]**2).reshape(m,hop).mean(1))+1e-9; envdb=20*np.log10(env)
    pk=int(np.argmax(env)); f['attack']=pk*0.005
    below=np.nonzero(envdb[pk:]<envdb[pk]-20)[0]; f['decay']=(below[0] if len(below) else m-pk)*0.005
    # pitch via YIN (cumulative mean normalised difference), frames of 2048
    W=1024;H=1024;lo=int(sr/1000);hi=W;ap=[];ps=[];ws=[]
    i=0
    while i+2*W<=len(x):
        fr=x[i:i+2*W].astype(np.float64); en=np.dot(fr[:W],fr[:W])
        i+=H
        if en<1e-6: continue
        d=np.zeros(hi)
        for tau in range(1,hi): d[tau]=np.sum((fr[:W]-fr[tau:tau+W])**2)
        c=np.cumsum(d[1:]); cm=np.ones(hi); cm[1:]=d[1:]*np.arange(1,hi)/(c+1e-12)
        tau=-1
        for t in range(lo,hi-1):
            if cm[t]<0.15:
                while t+1<hi and cm[t+1]<cm[t]: t+=1
                tau=t;break
        if tau<0: tau=lo+int(np.argmin(cm[lo:hi]))
        ap.append(cm[tau]); ps.append(sr/tau); ws.append(en)
    if ap:
        ap=np.array(ap);ps=np.array(ps);ws=np.array(ws)
        f['harm']=float(1-np.clip((ap*ws).sum()/ws.sum(),0,1))
        v=ap<0.2
        if v.sum()>=1:
            lp=np.log2(ps[v]); f['pitch']=float(2**np.median(lp)); f['pitchVar']=float(np.std(lp)*12)
        else: f['pitch']=0.0;f['pitchVar']=0.0
    else: f['harm']=0.0;f['pitch']=0.0;f['pitchVar']=0.0
    # formant band ratio 300-3000 Hz
    f['mid']=float(S[:,(fq>300)&(fq<3000)].sum()/tot)
    return f
def classify(f):
    if f['high']>0.45 or f['centroid']>6000: return 'hat'
    if f['low']>0.5 and f['centroid']<160 and f['pitch']<75: return 'kick'
    if f['flatness']>0.04 and f['centroid']>450: return 'snare'
    if f['harm']<0.5 and 800<f['centroid']<6000: return 'snare'
    if f['harm']>0.8 and f['dur']>0.25 and 0.1<f['pitchVar']<2.0 and 80<f['pitch']<1000 and f['mid']>0.6 and f['flatness']>8e-6: return 'vocal'
    if f['harm']>0.8 and f['flatness']<0.01 and f['decay']>=0.1: return 'tonal'
    return 'perc'
if __name__=="__main__":
    x,sr=decode(sys.argv[1]); mono=x.mean(1)
    hits=find_hits(mono,sr)
    truth=json.load(open(sys.argv[2])) if len(sys.argv)>2 else []
    ok=0
    for h in hits:
        f=features(mono[h['start']:h['end']],sr); h['f']=f; h['g']=classify(f)
        t=[t for t in truth if abs(t['start']-h['start']/sr)<0.03]
        tl=t[0]['label'] if t else '??'; ok+= tl==h['g']
        print(f"{h['start']/sr:7.2f} {(h['end']-h['start'])/sr:5.2f}s {tl:6} -> {h['g']:6} " + " ".join(f"{k}={v:.3g}" for k,v in f.items()) + (f"  {t[0].get('name','')}" if t else ""))
    print(len(hits),"hits; truth",len([t for t in truth if t['label']!='dense']),"; correct",ok)

def descriptor(x,sr,f):
    S,fq=stft(x[:int(sr*0.25)],sr,N=2048,H=512)
    spec=S.sum(0)
    edges=40*(16000/40)**(np.arange(17)/16)
    bands=np.array([spec[(fq>=edges[i])&(fq<edges[i+1])].sum() for i in range(16)])+1e-12
    bd=10*np.log10(bands); bd=np.clip(bd-bd.max(),-60,0)/60
    hop=int(sr*0.005); m=max(1,len(x)//hop)
    env=np.sqrt((x[:m*hop]**2).reshape(m,hop).mean(1))+1e-9 if len(x)>=hop else np.array([1e-9])
    edb=20*np.log10(env); pk=int(np.argmax(env))
    ev=[]
    for ms in [0,10,25,50,100,200,400,800]:
        j=pk+ms//5; v=edb[j]-edb[pk] if j<len(edb) else -60
        ev.append(max(-60,v)/60)
    d=list(bd)+ev+[np.log2(max(f['dur'],0.01))*0.3]
    d.append(np.log2(f['pitch']/100)*2 if (f['harm']>0.8 and f['pitch']>0) else 0)
    return np.array(d)
def stack(hits,tight=0.5):
    thr=0.04+0.16*(1-tight)   # tight=1 -> 0.04, tight=0 -> 0.20
    order=sorted(range(len(hits)),key=lambda i:-quality(hits[i]))
    stacks=[]
    for i in order:
        h=hits[i]; best=None;bd=1e9
        for s in stacks:
            if s['g']!=h['g']: continue
            d=np.sqrt(np.mean((s['d']-h['d'])**2))
            if d<thr and d<bd: best=s;bd=d
        if best: best['members'].append(i)
        else: stacks.append(dict(g=h['g'],d=h['d'],lead=i,members=[i]))
    return stacks
def quality(h):
    q=min(h['peakDb'],-1.0)
    if h['peakDb']>-0.1: q-=6
    return q
