"""Workshop, street, and neutral utility materials in repeating UV coordinates."""
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from workshop import draw_workshop
from metalwork import render_metal

KEYS = ('gen_log_end','metpat64shadow','ws_corr_2_plain','cj_corrigated','cj_chrome2',
        'ws_trans_concr','ws_oldpainted2','redwhite_stripe','offwhitebrix','rooftiles1',
        'gen_log','cardboxes_128','sw_sheddoor2','bow_loadingbay_door','ws_fluorescent1',
        'black32','black16','white')

def draw_service(key,u,v,r,noise,fine):
    h,w=u.shape
    if key in ('black32','black16','white'):
        side={'black32':32,'black16':16,'white':64}[key]
        return Image.new('RGB',(side,side),'white' if key=='white' else 'black')
    if key=='gen_log_end':
        return draw_workshop(dict(finish='endgrain',vertical=False,color=[156,117,88]),u,v,r,noise,fine)
    if key=='metpat64shadow':
        return render_metal(key,dict(finish='tread',index=0,color=[45,43,39]),u,v,r,noise,fine)
    rough=noise(29)
    weather=noise(6)
    tone=4*rough+5*weather+2*fine
    def rib(phase):
        return np.cos(2*np.pi*phase)
    def joint(phase,width):
        return np.exp(-(np.abs((phase+.5)%1-.5)/width)**2)
    if key in ('ws_corr_2_plain','cj_corrigated','sw_sheddoor2','bow_loadingbay_door'):
        roller=key in ('sw_sheddoor2','bow_loadingbay_door')
        base={'ws_corr_2_plain':[129,141,147],'cj_corrigated':[76,72,63],
              'sw_sheddoor2':[151,154,140],'bow_loadingbay_door':[106,110,104]}[key]
        phase=(v if roller else u)*(24 if roller else 18)
        tone+=13*rib(phase)-12*joint(phase,.08)
        tone-=14*joint(v+.012*weather,.085)
        if key=='cj_corrigated':
            tone-=22*joint(v*2,.043)
    elif key=='gen_log':
        base=[92,91,65]
        wave=u*26+.44*noise(4)+.32*noise(15)
        tone+=14*rib(wave)-18*joint(wave,.075)+6*fine
    elif key in ('offwhitebrix','rooftiles1'):
        roof=key=='rooftiles1'
        base=[87,78,74] if roof else [180,168,147]
        rows=6 if roof else 8
        row=(v*rows).astype(int)
        col=u*5+.5*(row%2)
        seam=np.maximum(joint(col,.035),joint(v*rows,.06))
        tone+=r.uniform(-10,10,(rows,5))[row,col.astype(int)%5]+(-33 if roof else 30)*seam
        tone-=11*joint(v*rows-.085,.055)
    elif key=='cj_chrome2':
        base=[66,72,73]
        tone=3*rough+74*np.exp(-((u-.22)/.085)**2)+47*np.exp(-((u-.74)/.09)**2)-30*rib(2*u)
    elif key=='redwhite_stripe':
        base=np.where((u<.5)[...,None],[170,44,36],[225,222,204])
    elif key=='cardboxes_128':
        base=[147,112,76]
        tone+=2*rib(98*u)-27*joint(2*u,.018)-23*joint(2*v,.014)
        tone+=15*np.where(np.abs((2*u+.5)%1-.5)<.058,1,0)
    elif key=='ws_fluorescent1':
        base=np.where((u<.5)[...,None],[212,212,200],[40,47,49])
        tone+=np.where(u<.5,6*rib(30*u)+8*rib(32*v),-21*joint(3*u,.055))
    else:
        base=[150,147,143] if key=='ws_trans_concr' else [185,181,174]
        tone+=8*noise(13)+3*fine
    image=Image.fromarray(np.uint8(np.clip(np.array(base)+tone[...,None],0,255)))
    pen=ImageDraw.Draw(image)
    if key=='sw_sheddoor2':
        for x in (.13,.62):
            pen.rectangle((int(x*w),int(.25*h),int((x+.24)*w),int(.39*h)),fill='#253639',outline='#57615c',width=max(2,w//85))
    if key=='bow_loadingbay_door':
        pen.rectangle((0,int(.41*h),w,int(.61*h)),fill='#b89a52')
        pen.text((w//2,h//2),'FREIGHT ACCESS',font=ImageFont.load_default(size=max(8,int(.09*h))),anchor='mm',fill='#393c33')
    return image
