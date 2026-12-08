"""Native Mesa/EGL offscreen pbuffer. No native window, display server or socket."""
import ctypes as C
class EGLSurface:
 def __init__(self,w,h):
  self.w=w;self.h=h;self.egl=C.CDLL('libEGL.so.1');self.gl=C.CDLL('libGL.so.1');e=self.egl
  declarations={
   'eglGetProcAddress':(C.c_void_p,[C.c_char_p]),'eglGetError':(C.c_uint,[]),
   'eglInitialize':(C.c_uint,[C.c_void_p,C.POINTER(C.c_int),C.POINTER(C.c_int)]),
   'eglBindAPI':(C.c_uint,[C.c_uint]),'eglChooseConfig':(C.c_uint,[C.c_void_p,C.POINTER(C.c_int),C.POINTER(C.c_void_p),C.c_int,C.POINTER(C.c_int)]),
   'eglCreatePbufferSurface':(C.c_void_p,[C.c_void_p,C.c_void_p,C.POINTER(C.c_int)]),'eglCreateContext':(C.c_void_p,[C.c_void_p,C.c_void_p,C.c_void_p,C.POINTER(C.c_int)]),
   'eglMakeCurrent':(C.c_uint,[C.c_void_p,C.c_void_p,C.c_void_p,C.c_void_p]),'eglDestroyContext':(C.c_uint,[C.c_void_p,C.c_void_p]),'eglDestroySurface':(C.c_uint,[C.c_void_p,C.c_void_p]),'eglTerminate':(C.c_uint,[C.c_void_p])}
  for n,(r,a)in declarations.items():f=getattr(e,n);f.restype=r;f.argtypes=a
  get=C.CFUNCTYPE(C.c_void_p,C.c_uint,C.c_void_p,C.POINTER(C.c_int))(e.eglGetProcAddress(b'eglGetPlatformDisplayEXT'))
  self.display=get(0x31DD,None,None);major=C.c_int();minor=C.c_int();self.check(e.eglInitialize(self.display,C.byref(major),C.byref(minor)),'initialize')
  self.version=f'{major.value}.{minor.value}';self.check(e.eglBindAPI(0x30A2),'bind OpenGL')
  attrs=(C.c_int*15)(0x3033,0x0001,0x3040,0x0008,0x3024,8,0x3023,8,0x3022,8,0x3021,8,0x3025,0,0x3038)
  config=C.c_void_p();count=C.c_int();self.check(e.eglChooseConfig(self.display,attrs,C.byref(config),1,C.byref(count)) and count.value,'choose pbuffer configuration')
  pbuffer=(C.c_int*5)(0x3057,w,0x3056,h,0x3038);self.surface=e.eglCreatePbufferSurface(self.display,config,pbuffer);self.check(self.surface,'create pbuffer')
  context=(C.c_int*7)(0x3098,3,0x30FB,3,0x30FD,1,0x3038);self.context=e.eglCreateContext(self.display,config,None,context);self.check(self.context,'create OpenGL3.3 core context')
  self.check(e.eglMakeCurrent(self.display,self.surface,self.surface,self.context),'make current')
  self.gl.glGetString.restype=C.c_char_p;self.gl.glGetString.argtypes=[C.c_uint]
  self.renderer=self.gl.glGetString(0x1F01).decode();self.gl_version=self.gl.glGetString(0x1F02).decode()
  self.gl.glBindFramebuffer.argtypes=[C.c_uint,C.c_uint]
  self.gl.glReadPixels.argtypes=[C.c_int,C.c_int,C.c_int,C.c_int,C.c_uint,C.c_uint,C.c_void_p]
  self.gl.glPixelStorei.argtypes=[C.c_uint,C.c_int];self.gl.glFinish.argtypes=[]
  g=self.gl
  for name,args in {'glGenTextures':[C.c_int,C.POINTER(C.c_uint)],'glBindTexture':[C.c_uint,C.c_uint],'glTexParameteri':[C.c_uint,C.c_uint,C.c_int],'glTexImage2D':[C.c_uint,C.c_int,C.c_int,C.c_int,C.c_int,C.c_int,C.c_uint,C.c_uint,C.c_void_p],'glGenFramebuffers':[C.c_int,C.POINTER(C.c_uint)],'glFramebufferTexture2D':[C.c_uint,C.c_uint,C.c_uint,C.c_uint,C.c_int],'glCheckFramebufferStatus':[C.c_uint]}.items():getattr(g,name).argtypes=args
  g.glCheckFramebufferStatus.restype=C.c_uint
  self.texture=C.c_uint();g.glGenTextures(1,C.byref(self.texture));g.glBindTexture(0x0DE1,self.texture.value)
  g.glTexParameteri(0x0DE1,0x2801,0x2601);g.glTexParameteri(0x0DE1,0x2800,0x2601)
  g.glTexImage2D(0x0DE1,0,0x8058,w,h,0,0x1908,0x1401,None)
  self.fbo=C.c_uint();g.glGenFramebuffers(1,C.byref(self.fbo));g.glBindFramebuffer(0x8D40,self.fbo.value)
  g.glFramebufferTexture2D(0x8D40,0x8CE0,0x0DE1,self.texture.value,0)
  assert g.glCheckFramebufferStatus(0x8D40)==0x8CD5,'Incomplete capture framebuffer'
  g.glBindFramebuffer(0x8D40,0);g.glBindTexture(0x0DE1,0)

 def check(self,ok,label):
  if not ok:raise RuntimeError('EGL '+label+' failed '+hex(self.egl.eglGetError()))
 def proc(self,name):return self.egl.eglGetProcAddress(name)
 def read(self,address):
  self.gl.glBindFramebuffer(0x8D40,self.fbo.value);self.gl.glPixelStorei(0x0D05,1);self.gl.glFinish();self.gl.glReadPixels(0,0,self.w,self.h,0x1908,0x1401,address);self.gl.glBindFramebuffer(0x8D40,0)
 def close(self):
  self.egl.eglMakeCurrent(self.display,None,None,None);self.egl.eglDestroyContext(self.display,self.context);self.egl.eglDestroySurface(self.display,self.surface);self.egl.eglTerminate(self.display)
