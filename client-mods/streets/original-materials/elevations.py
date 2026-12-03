"""Paint repeating window bays in plaster or masonry and framed glass walls."""
import numpy as np
from PIL import Image


def draw_elevation(spec,u,v,rng,noise,fine):
    cols,rows=spec["bays"]
    x,y=u*cols,v*rows
    col,row=x.astype(int),y.astype(int)
    fx,fy=x%1,y%1
    left,top,right,bottom=spec["opening"]
    tx=(fx-left)/(right-left)
    ty=(fy-top)/(bottom-top)
    gx,gy=spec["panes"]
    px,py=tx*gx,ty*gy
    width,height=u.shape[1]/cols,v.shape[0]/rows
    border=np.minimum.reduce([(fx-left)*width,(right-fx)*width,(fy-top)*height,(bottom-fy)*height])
    inside=border>=0
    wear=noise(17)
    wall=np.asarray(spec["wall"])+ (3*noise(6)+3*wear+1.8*fine)[...,None]
    wall-=np.exp(-((border+1.7)/2.1)**2)[...,None]*13
    wall+=np.exp(-((border+3.6)/1.6)**2)[...,None]*7
    reflection=7*noise(4)+6*np.sin(2*np.pi*(u+.17*v))+rng.uniform(-9,9,(rows,cols))[row,col]
    if spec["blinds"]:
        reflection+=4*np.cos(2*np.pi*(ty*18+.05*wear))
    glass=np.asarray(spec["glass"])+reflection[...,None]+fine[...,None]
    edge_x=np.minimum(px%1,1-px%1)*width*(right-left)/gx
    edge_y=np.minimum(py%1,1-py%1)*height*(bottom-top)/gy
    distance=np.minimum(edge_x,edge_y)
    thickness=max(.9,min(width*(right-left)/gx,height*(bottom-top)/gy)*spec["bar"])
    frame=np.asarray(spec["frame"])+(2*fine+3*np.cos(np.pi*distance/thickness))[...,None]
    metal=np.clip(thickness+.5-distance,0,1)[...,None]
    rgb=np.where(inside[...,None],glass*(1-metal)+frame*metal,wall)
    return Image.fromarray(np.uint8(np.clip(rgb,0,255)))
