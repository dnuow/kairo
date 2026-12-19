// Pin and isolate a seekable stdin file; no media filename or metadata in argv.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using Microsoft.Win32.SafeHandles;
internal static class WindowsNativePacket {
  const uint CreateNoWindow=0x08000000, StartExtended=0x00080000, StartStd=0x100;
  const uint Inherit=1, DuplicateSameAccess=2, WaitObject=0, WaitTimeout=258;
  [StructLayout(LayoutKind.Sequential)] struct Security {
    internal int size; internal IntPtr descriptor; [MarshalAs(UnmanagedType.Bool)] internal bool inherit;
  }
  [StructLayout(LayoutKind.Sequential)] struct Startup {
    internal int cb; internal IntPtr reserved,desktop,title;
    internal uint x,y,width,height,columns,lines,fill,flags;
    internal ushort show,reservedSize; internal IntPtr reservedBytes,input,output,error;
  }
  [StructLayout(LayoutKind.Sequential)] struct StartupEx {internal Startup startup;internal IntPtr attributes;}
  [StructLayout(LayoutKind.Sequential)] struct ProcessInfo {internal IntPtr process,thread; internal uint pid,tid;}
  [DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
  [DllImport("kernel32.dll",SetLastError=true)]
  static extern bool DuplicateHandle(IntPtr mine,SafeFileHandle original,IntPtr destination,out SafeFileHandle copy,uint access,bool inherit,uint options);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool CreatePipe(out SafeFileHandle read,out SafeFileHandle write,ref Security sa,int size);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool SetHandleInformation(SafeFileHandle h,uint mask,uint flags);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool InitializeProcThreadAttributeList(IntPtr list,uint count,uint flags,ref UIntPtr bytes);
  [DllImport("kernel32.dll",SetLastError=true)]
  static extern bool UpdateProcThreadAttribute(IntPtr list,uint flags,UIntPtr attribute,IntPtr values,UIntPtr bytes,IntPtr old,IntPtr oldBytes);
  [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(IntPtr list);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern bool CreateProcessW(string module,StringBuilder command,IntPtr processAttrs,IntPtr threadAttrs,bool inherit,uint flags,
      IntPtr environ,string cwd,ref StartupEx startup,out ProcessInfo process);
  [DllImport("kernel32.dll",SetLastError=true)] static extern uint WaitForSingleObject(SafeFileHandle h,uint milliseconds);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool TerminateProcess(SafeFileHandle h,uint code);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetExitCodeProcess(SafeFileHandle h,out uint code);
  static void Require(bool good){if(!good)throw new TagProblem("PRESERVATION_UNVERIFIED");}
  static string HashPackets(Stream stream){
    using(var sha=SHA256.Create()){
      var bytes=new byte[65536];int n;long total=0;
      while((n=stream.Read(bytes,0,bytes.Length))!=0){
        total+=n;Require(total<=67108864L);sha.TransformBlock(bytes,0,n,bytes,0);
      }
      Require(total>0);sha.TransformFinalBlock(new byte[0],0,0);return Convert.ToBase64String(sha.Hash);
    }
  }
  static int DrainError(Stream stream){
    var bytes=new byte[4096];int total=0,n;
    while((n=stream.Read(bytes,0,bytes.Length))!=0){total+=n;Require(total<=16384);}
    return total;
  }
  internal static string Read(string exe,string media,bool omitTagCopy,int millis){
    Require(millis>=1&&millis<=90000);
    SafeFileHandle inputHandle=null,stdoutRead=null,stdoutWrite=null,stderrRead=null,stderrWrite=null,process=null,thread=null;
    IntPtr list=IntPtr.Zero,handles=IntPtr.Zero;bool madeList=false,exited=false;
    using(var mediaFile=new FileStream(media,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      try{
        IntPtr cur=GetCurrentProcess();Require(DuplicateHandle(cur,mediaFile.SafeFileHandle,cur,out inputHandle,0,true,DuplicateSameAccess));
        var attrs=new Security{size=Marshal.SizeOf(typeof(Security)),inherit=true};
        Require(CreatePipe(out stdoutRead,out stdoutWrite,ref attrs,65536));Require(SetHandleInformation(stdoutRead,Inherit,0));
        Require(CreatePipe(out stderrRead,out stderrWrite,ref attrs,16384));Require(SetHandleInformation(stderrRead,Inherit,0));
        UIntPtr bytes=UIntPtr.Zero;InitializeProcThreadAttributeList(IntPtr.Zero,1,0,ref bytes);
        Require(bytes.ToUInt64()>0&&bytes.ToUInt64()<65536);
        list=Marshal.AllocHGlobal((int)bytes.ToUInt64());Require(InitializeProcThreadAttributeList(list,1,0,ref bytes));madeList=true;
        handles=Marshal.AllocHGlobal(IntPtr.Size*3);
        Marshal.WriteIntPtr(handles,0,inputHandle.DangerousGetHandle());
        Marshal.WriteIntPtr(handles,IntPtr.Size,stdoutWrite.DangerousGetHandle());
        Marshal.WriteIntPtr(handles,IntPtr.Size*2,stderrWrite.DangerousGetHandle());
        Require(UpdateProcThreadAttribute(list,0,new UIntPtr(0x00020002u),handles,new UIntPtr((uint)(IntPtr.Size*3)),IntPtr.Zero,IntPtr.Zero));
        var start=new StartupEx{attributes=list,startup=new Startup{
            cb=Marshal.SizeOf(typeof(StartupEx)),flags=StartStd,input=inputHandle.DangerousGetHandle(),
            output=stdoutWrite.DangerousGetHandle(),error=stderrWrite.DangerousGetHandle()}};
        string fixedOptions="-v error -protocol_whitelist fd -show_packets -show_entries packet=stream_index,pts,dts,duration,size,flags,data_hash"+
             (omitTagCopy?":packet_tags=":"")+" -show_data_hash SHA256 -of csv=p=0 fd:";
        ProcessInfo created;
        var cmd=new StringBuilder("ffprobe.exe "+fixedOptions);
        Require(CreateProcessW(exe,cmd,IntPtr.Zero,IntPtr.Zero,true,StartExtended|CreateNoWindow,IntPtr.Zero,
            Path.GetDirectoryName(exe),ref start,out created));
        process=new SafeFileHandle(created.process,true);thread=new SafeFileHandle(created.thread,true);
        inputHandle.Dispose();stdoutWrite.Dispose();stderrWrite.Dispose();thread.Dispose();
        using(var response=new FileStream(stdoutRead,FileAccess.Read,65536,false))
        using(var diagnostic=new FileStream(stderrRead,FileAccess.Read,4096,false)){
          var output=Task.Factory.StartNew(()=>HashPackets(response));
          var error=Task.Factory.StartNew(()=>DrainError(diagnostic));
          var deadline=System.Diagnostics.Stopwatch.StartNew();
          while(deadline.ElapsedMilliseconds<millis&&!output.IsFaulted&&!error.IsFaulted){
            uint wait=WaitForSingleObject(process,50);
            if(wait==WaitObject){exited=true;break;}
            Require(wait==WaitTimeout);
          }
          if(!exited){TerminateProcess(process,1);WaitForSingleObject(process,2000);exited=true;Require(false);}
          uint code;Require(GetExitCodeProcess(process,out code)&&code==0);
          Require(Task.WaitAll(new Task[]{output,error},2000)&&error.Result==0);
          return output.Result;
        }
      }catch{throw new TagProblem("PRESERVATION_UNVERIFIED");}
      finally{
        if(process!=null&&!exited){TerminateProcess(process,1);WaitForSingleObject(process,2000);}
        if(thread!=null)thread.Dispose();if(process!=null)process.Dispose();
        if(inputHandle!=null)inputHandle.Dispose();
        if(stdoutWrite!=null)stdoutWrite.Dispose();if(stdoutRead!=null)stdoutRead.Dispose();
        if(stderrWrite!=null)stderrWrite.Dispose();if(stderrRead!=null)stderrRead.Dispose();
        if(madeList)DeleteProcThreadAttributeList(list);
        if(list!=IntPtr.Zero)Marshal.FreeHGlobal(list);if(handles!=IntPtr.Zero)Marshal.FreeHGlobal(handles);
      }
    }
  }
}

