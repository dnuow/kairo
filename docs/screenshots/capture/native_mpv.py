"""Capture the real libmpv framebuffer. PNG encoding only; no image compositing."""
import argparse,ctypes as C,json,os,time,hashlib
from pathlib import Path
from PIL import Image
class RenderParam(C.Structure): _fields_=[('type',C.c_int),('data',C.c_void_p)]
class Event(C.Structure): _fields_=[('event_id',C.c_int),('error',C.c_int),('reply_userdata',C.c_uint64),('data',C.c_void_p)]
class LogMessage(C.Structure): _fields_=[('prefix',C.c_char_p),('level',C.c_char_p),('text',C.c_char_p),('log_level',C.c_int)]
class NativeMPV:
 def __init__(self,library,config=None,script=None,width=1280,height=720,log=None,pixel_format='rgb0',renderer='gl'):
  self.lib=C.CDLL(str(library));l=self.lib;self.logs=[];self.frames=0;self.events=[];self.commands=[];self.w=width;self.h=height;self.pixel_format=pixel_format;self.renderer=renderer;self.egl=None
  declarations={
   'mpv_create':(C.c_void_p,[]),'mpv_set_option_string':(C.c_int,[C.c_void_p,C.c_char_p,C.c_char_p]),'mpv_initialize':(C.c_int,[C.c_void_p]),
   'mpv_error_string':(C.c_char_p,[C.c_int]),'mpv_request_log_messages':(C.c_int,[C.c_void_p,C.c_char_p]),'mpv_command_async':(C.c_int,[C.c_void_p,C.c_uint64,C.POINTER(C.c_char_p)]),
   'mpv_wait_event':(C.POINTER(Event),[C.c_void_p,C.c_double]),'mpv_get_property_string':(C.c_void_p,[C.c_void_p,C.c_char_p]),'mpv_free':(None,[C.c_void_p]),
   'mpv_render_context_create':(C.c_int,[C.POINTER(C.c_void_p),C.c_void_p,C.POINTER(RenderParam)]),'mpv_render_context_render':(C.c_int,[C.c_void_p,C.POINTER(RenderParam)]),
   'mpv_render_context_update':(C.c_uint64,[C.c_void_p]),'mpv_render_context_free':(None,[C.c_void_p]),'mpv_terminate_destroy':(None,[C.c_void_p])}
  for name,(ret,args)in declarations.items():fn=getattr(l,name);fn.restype=ret;fn.argtypes=args
  self.hmpv=l.mpv_create();assert self.hmpv
  opts={'vo':'libmpv','ao':'null','idle':'yes','pause':'yes','keep-open':'yes','terminal':'no','load-scripts':'no','osc':'no','osd-level':'0','hwdec':'no','gpu-sw':'yes','gpu-shader-cache':'no','gpu-dumb-mode':'yes','force-window':'no','input-default-bindings':'no'}
  if os.getenv('KAIRO_CAPTURE_SWS_ZIMG'):opts['sws-allow-zimg']=os.getenv('KAIRO_CAPTURE_SWS_ZIMG')
  if config:opts['config-dir']=str(config);opts['config']='yes'
  else:opts['config']='no'
  if script:opts['scripts']=str(script)
  if log:opts['log-file']=str(log)
  for name,value in opts.items():self.check(l.mpv_set_option_string(self.hmpv,name.encode(),value.encode()),'option '+name)
  if renderer=='gl':
   from egl_surface import EGLSurface
   self.egl=EGLSurface(width,height)
  self.check(l.mpv_initialize(self.hmpv),'initialize');self.check(l.mpv_request_log_messages(self.hmpv,b'warn'),'logs')
  self.ctx=C.c_void_p()
  if renderer=='gl':
   callback=C.CFUNCTYPE(C.c_void_p,C.c_void_p,C.c_char_p)
   class GLInit(C.Structure): _fields_=[('get_proc_address',callback),('ctx',C.c_void_p)]
   self.gl_callback=callback(lambda context,name:self.egl.proc(name));self.gl_init=GLInit(self.gl_callback,None)
   api=C.create_string_buffer(b'opengl');params=(RenderParam*3)(RenderParam(1,C.cast(api,C.c_void_p)),RenderParam(2,C.cast(C.byref(self.gl_init),C.c_void_p)),RenderParam(0,None))
  else:
   api=C.create_string_buffer(b'sw');params=(RenderParam*2)(RenderParam(1,C.cast(api,C.c_void_p)),RenderParam(0,None))
  self.check(l.mpv_render_context_create(C.byref(self.ctx),self.hmpv,params),'native '+renderer+' render context')
  self.size=(C.c_int*2)(width,height);self.fmt=C.create_string_buffer(pixel_format.encode());self.stride=C.c_size_t(width*4);self.no_wait=C.c_int(0)
  self.storage=(C.c_ubyte*(width*height*4+64))();self.pixel_address=(C.addressof(self.storage)+63)&~63
  self.render_params=(RenderParam*6)(RenderParam(17,C.cast(self.size,C.c_void_p)),RenderParam(18,C.cast(self.fmt,C.c_void_p)),RenderParam(19,C.cast(C.byref(self.stride),C.c_void_p)),RenderParam(20,self.pixel_address),RenderParam(12,C.cast(C.byref(self.no_wait),C.c_void_p)),RenderParam(0,None))
  if renderer=='gl':
   class FBO(C.Structure): _fields_=[('fbo',C.c_int),('w',C.c_int),('h',C.c_int),('internal_format',C.c_int)]
   self.fbo=FBO(self.egl.fbo.value,width,height,0x8058);self.flip=C.c_int(0)
   self.render_params=(RenderParam*4)(RenderParam(3,C.cast(C.byref(self.fbo),C.c_void_p)),RenderParam(4,C.cast(C.byref(self.flip),C.c_void_p)),RenderParam(12,C.cast(C.byref(self.no_wait),C.c_void_p)),RenderParam(0,None))
  self.command('set','force-window','yes')
 def check(self,r,label):
  if r<0:raise RuntimeError(label+': '+self.lib.mpv_error_string(r).decode())
 def command(self,*parts):
  self.commands.append(list(parts));args=(C.c_char_p*(len(parts)+1))(*[str(p).encode()for p in parts],None)
  self.check(self.lib.mpv_command_async(self.hmpv,len(self.commands),args),'command '+str(parts))
 def prop(self,name):
  ptr=self.lib.mpv_get_property_string(self.hmpv,name.encode())
  if not ptr:return None
  try:return C.string_at(ptr).decode('utf-8','replace')
  finally:self.lib.mpv_free(ptr)
 def draw(self):
  flags=self.lib.mpv_render_context_update(self.ctx)
  if flags & 1:
   self.check(self.lib.mpv_render_context_render(self.ctx,self.render_params),'native frame render');self.frames+=1
 def pump(self,seconds):
  end=time.monotonic()+seconds
  while time.monotonic()<end:
   while True:
    e=self.lib.mpv_wait_event(self.hmpv,0).contents
    if e.event_id==0:break
    if e.event_id==2 and e.data:
     msg=C.cast(e.data,C.POINTER(LogMessage)).contents
     self.logs.append({'prefix':msg.prefix.decode(),'level':msg.level.decode(),'text':msg.text.decode('utf-8','replace').rstrip()})
    else:self.events.append({'id':e.event_id,'error':e.error,'reply_userdata':e.reply_userdata})
   self.draw();time.sleep(.02)
 def save(self,path):
  self.draw()
  if self.egl:self.egl.read(self.pixel_address)
  pixels=C.string_at(self.pixel_address,self.w*self.h*4)
  Image.frombytes('RGB',(self.w,self.h),pixels,'raw','BGRX' if self.renderer=='sw' and self.pixel_format=='bgr0' else 'RGBX',self.w*4,1).save(path,format='PNG')
  return {'file':str(path),'sha256':hashlib.sha256(Path(path).read_bytes()).hexdigest(),'width':self.w,'height':self.h,'framebuffer':('native libmpv OpenGL renderer / surfaceless EGL pbuffer / '+self.egl.renderer if self.egl else 'native libmpv software renderer '+self.pixel_format)+'; direct PNG encoding','properties':{k:self.prop(k)for k in ('mpv-version','media-title','path','time-pos','duration','video-codec','video-params','osd-dimensions','pause','video-out-params','current-vo')}}
 def close(self):
  self.command('set','force-window','no');self.command('stop');self.pump(.2)
  self.lib.mpv_render_context_free(self.ctx);self.lib.mpv_terminate_destroy(self.hmpv)
  if self.egl:self.egl.close()
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--library',required=True);p.add_argument('--config');p.add_argument('--script');p.add_argument('--media');p.add_argument('--output',required=True);p.add_argument('--mode',default='home');p.add_argument('--seek',default='0');p.add_argument('--format',default='rgb0',choices=['rgb0','bgr0']);p.add_argument('--renderer',default='gl',choices=['sw','gl']);a=p.parse_args()
 output=Path(a.output);output.parent.mkdir(parents=True,exist_ok=True)
 m=NativeMPV(a.library,a.config,a.script,log=output.with_suffix('.log'),pixel_format=a.format,renderer=a.renderer)
 try:
  if a.media:m.command('loadfile',a.media);m.pump(2);m.command('seek',a.seek,'absolute+exact')
  if a.script:m.command('script-message','capture-scene',a.mode)
  m.pump(4);info=m.save(output);info.update(logs=m.logs,commands=m.commands,frames=m.frames)
  output.with_suffix('.json').write_text(json.dumps(info,indent=2,ensure_ascii=False));print(json.dumps({'saved':str(output),'frames':m.frames,'media_title':info['properties']['media-title'],'osd':info['properties']['osd-dimensions'],'logs':m.logs[-8:]},ensure_ascii=False))
 finally:m.close()
