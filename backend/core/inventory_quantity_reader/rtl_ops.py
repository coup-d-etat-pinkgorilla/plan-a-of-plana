"""Small connected-component and correlation operations using shipped NumPy only."""
import numpy as np


def components(image):
    foreground=np.asarray(image,dtype=bool);h,w=foreground.shape
    labels=np.zeros((h,w),dtype=np.int32);stats=[[0,0,w,h,int((~foreground).sum())]]
    for y,x in zip(*np.where(foreground)):
        if labels[y,x]:continue
        index=len(stats);labels[y,x]=index;stack=[(int(y),int(x))]
        left=right=int(x);top=bottom=int(y);area=0
        while stack:
            cy,cx=stack.pop();area+=1
            left=min(left,cx);right=max(right,cx);top=min(top,cy);bottom=max(bottom,cy)
            for ny in range(max(0,cy-1),min(h,cy+2)):
                for nx in range(max(0,cx-1),min(w,cx+2)):
                    if foreground[ny,nx] and not labels[ny,nx]:
                        labels[ny,nx]=index;stack.append((ny,nx))
        stats.append([left,top,right-left+1,bottom-top+1,area])
    return len(stats),labels,np.asarray(stats,dtype=np.int32),None


def holes(mask):
    # Four-connected exterior fill matches the existing mask-hole operation.
    m=np.pad(np.asarray(mask,dtype=bool),1);outside=np.zeros_like(m);outside[0,0]=True
    stack=[(0,0)];h,w=m.shape
    while stack:
        y,x=stack.pop()
        for ny,nx in ((y-1,x),(y+1,x),(y,x-1),(y,x+1)):
            if 0<=ny<h and 0<=nx<w and not m[ny,nx] and not outside[ny,nx]:
                outside[ny,nx]=True;stack.append((ny,nx))
    return (~(outside|m))[1:-1,1:-1]


def correlate(image,kernel):
    # Only valid offsets are returned; no circular wrap enters their sums.
    shape=tuple(1<<(int(n)-1).bit_length() for n in image.shape)
    result=np.fft.irfft2(np.fft.rfft2(image,s=shape)*np.conj(np.fft.rfft2(kernel,s=shape)),s=shape)
    return result[:image.shape[0]-kernel.shape[0]+1,:image.shape[1]-kernel.shape[1]+1]


def correlation_sums(observed,valid,template,pos,neg):
    """Share spectra between the six sums defining the unchanged loss."""
    shape=tuple(1<<(int(n)-1).bit_length() for n in observed.shape)
    fields={key:np.fft.rfft2(a,s=shape) for key,a in
            (('v',valid),('o',observed),('o2',observed*observed))}
    kernels={key:np.conj(np.fft.rfft2(a,s=shape)) for key,a in
             (('p',pos),('n',neg),('tp',template*pos),('t2p',template*template*pos))}
    h=observed.shape[0]-template.shape[0]+1;w=observed.shape[1]-template.shape[1]+1
    return tuple(np.fft.irfft2(fields[f]*kernels[k],s=shape)[:h,:w]
                 for f,k in (('v','p'),('v','n'),('v','t2p'),('o','tp'),('o2','p'),('o2','n')))
