import cv2,numpy as np,sys
from pathlib import Path
from PIL import Image
from scipy import sparse
from scipy.sparse.linalg import spsolve
cv2.setNumThreads(2)
source,reference,output=map(Path,sys.argv[1:4])
read=lambda p:np.array(Image.open(p).convert('RGB'))
src=read(source); ref=read(reference); h,w=ref.shape[:2]
small=cv2.resize(src,(w,h),interpolation=cv2.INTER_AREA)
gray=lambda im:cv2.cvtColor(im,cv2.COLOR_RGB2GRAY)
sift=cv2.SIFT_create(nfeatures=9000,contrastThreshold=.018)
k1,d1=sift.detectAndCompute(gray(small),None); k2,d2=sift.detectAndCompute(gray(ref),None)
matches=cv2.BFMatcher().knnMatch(d1,d2,k=2)
good=[m for m,n in matches if m.distance<.73*n.distance]
if len(good)<20: raise ValueError('Insufficient matching features')
p=np.float32([k1[m.queryIdx].pt for m in good]); q=np.float32([k2[m.trainIdx].pt for m in good])
H,inliers=cv2.findHomography(p,q,cv2.RANSAC,2)
if H is None or inliers.sum()<15: raise ValueError('Unreliable alignment')
aligned=cv2.warpPerspective(small,H,(w,h),flags=cv2.INTER_CUBIC)
prep=lambda im:cv2.createCLAHE(2,(12,16)).apply(gray(im))
flow=cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM); flow.setFinestScale(1)
f=flow.calc(prep(ref),prep(aligned),None)
yy,xx=np.mgrid[:h,:w].astype('float32')
aligned=cv2.remap(aligned,xx+f[:,:,0],yy+f[:,:,1],cv2.INTER_CUBIC)
# Reference print interior, excluding the paper border. Coordinates relative to the provided reference.
mask=(xx/w>.06)&(xx/w<.93)&(yy/h>.06)&(yy/h<.81)&(np.linalg.norm(f,axis=2)<12)
A=cv2.GaussianBlur(aligned,(0,0),2).astype('float32')/255
B=cv2.GaussianBlur(ref,(0,0),2).astype('float32')/255
ys,xs=np.where(mask); rng=np.random.default_rng(214); ix=rng.choice(len(xs),min(180000,len(xs)),False); xs=xs[ix]; ys=ys[ix]
X=A[ys,xs].astype(float); Y=B[ys,xs].astype(float)
N=17; M=N**3
def design(x):
 z=np.clip(x,0,1)*(N-1); lo=np.minimum(z.astype(int),N-2); t=z-lo
 rows=[]; cols=[]; vals=[]
 for b in range(2):
  for g in range(2):
   for r in range(2):
    rows.append(np.arange(len(x))); cols.append((lo[:,0]+r)+N*(lo[:,1]+g)+N*N*(lo[:,2]+b))
    vals.append((t[:,0] if r else 1-t[:,0])*(t[:,1] if g else 1-t[:,1])*(t[:,2] if b else 1-t[:,2]))
 return sparse.csr_matrix((np.concatenate(vals),(np.concatenate(rows),np.concatenate(cols))),shape=(len(x),M))
D=design(X)
def curvature():
 rows=[];cols=[];vals=[];row=0
 for b in range(N):
  for g in range(N):
   for r in range(N):
    pos=[r,g,b]
    for axis,step in enumerate([1,N,N*N]):
     if pos[axis] in (0,N-1): continue
     i=r+N*g+N*N*b
     rows.extend([row]*3);cols.extend([i-step,i,i+step]);vals.extend([1,-2,1]);row+=1
 return sparse.csr_matrix((vals,(rows,cols)),shape=(row,M))
L=curvature(); penalty=L.T@L
train=(xs//64+ys//64)%5!=0
delta=Y-X
def fit(use,lam=50,prior=.3):
 T=D[use]; target=delta[use]; weight=np.ones(use.sum())
 for _ in range(6):
  Tw=T.multiply(weight[:,None]); lhs=T.T@Tw+lam*penalty+prior*sparse.eye(M,format='csr')
  coef=spsolve(lhs.tocsc(),T.T@(weight[:,None]*target))
  err=np.linalg.norm(T@coef-target,axis=1)
  weight=np.minimum(1,.045/np.maximum(err,1e-8))
 return coef
def score(P):
 lab=lambda x:cv2.cvtColor(np.ascontiguousarray(np.clip(x,0,1).astype('float32')[:,None,:]),cv2.COLOR_RGB2LAB)[:,0,:]
 de=np.linalg.norm(lab(P)-lab(Y[~train]),axis=1)
 return np.percentile(de,[50,90]).round(2),round(float(de.mean()),2)
print('matches/inliers',len(good),int(inliers.sum()),'samples',len(X),flush=True)
print('baseline',score(X[~train]),flush=True)
for lam in [5,50,300]:
 c=fit(train,lam)
 print('lambda',lam,score(X[~train]+D[~train]@c),flush=True)
coef=fit(np.ones(len(X),bool),50)
# CIColorCubeWithColorSpace expects linear premultiplied RGBA float texels, red varies fastest.
def linear(s):return np.where(s<=.04045,s/12.92,((s+.055)/1.055)**2.4)
def encoded(s):return np.where(s<=.0031308,s*12.92,1.055*np.maximum(s,0)**(1/2.4)-.055)
size=33
b,g,r=np.mgrid[0:size,0:size,0:size].astype(float)/(size-1)
grid=np.stack([r,g,b],axis=-1).reshape(-1,3)
x=encoded(grid)
out=np.clip(x+design(x)@coef,0,1)
rgba=np.concatenate([linear(out),np.ones((len(out),1))],axis=1).astype('<f4')
output.write_bytes(rgba.tobytes())
