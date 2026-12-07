"""Exact fixed-size operations, with Pillow fallback outside the L-mode domain."""
import numpy as np
from PIL import Image,ImageFilter

def max_filter5(image):
    if image.mode!='L':return image.filter(ImageFilter.MaxFilter(5))
    pixels=np.frombuffer(image.tobytes(),dtype=np.uint8).reshape(image.height,image.width)
    # A rectangular maximum is separable. Edge replication matches Pillow.
    padded=np.pad(pixels,((0,0),(2,2)),mode='edge')
    horizontal=padded[:,:image.width].copy()
    for shift in range(1,5):np.maximum(horizontal,padded[:,shift:shift+image.width],out=horizontal)
    padded=np.pad(horizontal,((2,2),(0,0)),mode='edge')
    result=padded[:image.height].copy()
    for shift in range(1,5):np.maximum(result,padded[shift:shift+image.height],out=result)
    return Image.fromarray(result)

def padded_uint16(pixels):
    extended=np.zeros((pixels.shape[0]+6,pixels.shape[1]+6),dtype=np.uint16)
    extended[3:-3,3:-3]=pixels
    return extended

def normalize(vector):
    # Same float64 reduce/divide and dot/sqrt as ndarray.mean / linalg.norm.
    vector-=vector.sum()/vector.size
    norm=np.sqrt(vector.dot(vector))
    return vector/norm if norm else np.zeros_like(vector)
