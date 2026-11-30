"""Encode the BC3 alpha planes of plant sprites while preserving their DXT color blocks."""
import struct

import numpy as np
from PIL import Image


def encode_alpha_blocks(alpha):
    h,w=alpha.shape
    padded=np.pad(alpha,((0,(-h)%4),(0,(-w)%4)),mode='edge')
    blocks=padded.reshape((h+3)//4,4,(w+3)//4,4).transpose(0,2,1,3).reshape(-1,16).astype(np.int32)
    low,high=blocks.min(1),blocks.max(1)
    inner_low=np.where(blocks==0,255,blocks).min(1)
    inner_high=np.where(blocks==255,0,blocks).max(1)
    candidates=((high,low,7),(np.minimum(inner_low,inner_high),np.maximum(inner_low,inner_high),5))
    best_error=np.full(len(blocks),2**31-1)
    best=np.zeros((len(blocks),8),dtype=np.uint8)
    for first,second,steps in candidates:
        levels=[first,second]
        levels.extend(((steps-i)*first+i*second)//steps for i in range(1,steps))
        if steps==5:
            levels.extend((np.zeros_like(low),np.full_like(high,255)))
        palette=np.stack(levels,axis=1)
        dist=np.abs(blocks[:,:,None]-palette[:,None,:])
        indices=dist.argmin(2)
        error=(dist.min(2)**2).sum(1)
        use=error<best_error
        best_error[use]=error[use]
        packed=np.bitwise_or.reduce(indices.astype(np.uint64) << (3*np.arange(16,dtype=np.uint64)),axis=1)
        best[use,0]=first[use]
        best[use,1]=second[use]
        best[use,2:]=packed.astype('<u8').view(np.uint8).reshape(-1,8)[use,:6]
    return best


def refine_cutout_alpha(native,source):
    out=bytearray(native)
    im=source.convert('RGBA')
    assert out[100:104]==b'DXT5'
    offset=112
    for level in range(out[109]):
        size=struct.unpack_from('<I',out,offset)[0]
        offset+=4
        blocks=np.frombuffer(out,np.uint8,count=size,offset=offset).reshape(-1,16)
        blocks[:,:8]=encode_alpha_blocks(np.asarray(im.getchannel('A')))
        offset+=size
        im=im.resize((max(1,im.width//2),max(1,im.height//2)),Image.Resampling.LANCZOS)
    return bytes(out)
