"""Small architectural materials for distant building meshes."""
import hashlib
import numpy as np
from PIL import Image,ImageDraw

def draw_housing(key,s,w,h):
    rng=np.random.default_rng(int.from_bytes(hashlib.sha256(key.encode()).digest()[:8],'little'))
    y,x=np.indices((h,w))
    u,v=(x+.5)/w,(y+.5)/h
    variation=rng.normal(0,2.9,(h,w))+2*np.cos(2*np.pi*(u*3+v*2))+2*np.sin(2*np.pi*(u*7-v*6))
    kind=s['kind']
    base=np.asarray(s['color'])
    def joint(phase,width):
        return np.exp(-(np.abs((phase+.5)%1-.5)/width)**2)
    if kind in ('brick','roof','block'):
        nx,ny={'brick':(4,7),'roof':(5,6),'block':(2,3)}[kind]
        row=(v*ny).astype(int)
        col=u*nx+.5*(row%2)
        variation+=rng.uniform(-13,13,(ny,nx))[row,col.astype(int)%nx]
        variation-=(26 if kind=='roof' else 17)*np.maximum(joint(col,.045),joint(v*ny,.057))
    elif kind in ('boards','metal','shutter'):
        phase=(v if kind=='shutter' else u)*(18 if kind!='boards' else 9)
        variation+=6*np.cos(2*np.pi*phase)-14*joint(phase,.07)
        if kind=='boards':
            variation+=5*np.sin(2*np.pi*(u*34+.22*np.sin(v*2*np.pi)))
    elif kind=='seawall':
        variation+=8*np.sin(v*3*np.pi)-16*joint(v*3,.06)
    elif kind=='gravel':
        variation+=rng.normal(0,5.5,(h,w))
    im=Image.fromarray(np.uint8(np.clip(base+variation[...,None],0,255)))
    pen=ImageDraw.Draw(im)
    def rect(bounds,fill,outline=None):
        a,b,c,d=bounds
        pen.rectangle((int(a*w),int(b*h),max(int(a*w),round(c*w)-1),max(int(b*h),round(d*h)-1)),
                      fill=fill,outline=outline)
    for a,b,c,d in s.get('windows',[]):
        rect((a,b,c,d),'#46575a','#7d837e')
        rect((a+.49*(c-a),b,a+.52*(c-a),d),'#737d78')
        rect((a,d,c,min(1,d+.018)),'#777468')
    for a,b,c,d in s.get('doors',[]):
        rect((a,b,c,d),'#68726d','#4d5755')
        rect((a+.12*(c-a),b+.11*(d-b),c-.12*(c-a),b+.35*(d-b)),'#38484b')
    for a,b,c,d in s.get('panels',[]):
        panel=tuple(np.uint8(np.clip(base*.79,0,255)))
        rect((a,b,c,d),panel,'#7b7972')
        if kind=='metal':
            for yy in np.linspace(b,d,14)[1:-1]:
                rect((a+.01,yy,c-.01,yy+1/h),tuple(int(n*.85) for n in panel))
        elif kind=='gravel':
            for xx in np.linspace(a,c,6)[1:-1]:
                rect((xx,b+.01,xx+1/w,d-.01),tuple(int(n*.72) for n in panel))
    return im
