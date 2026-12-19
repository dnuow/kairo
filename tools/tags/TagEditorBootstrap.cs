using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;

internal static class ReleaseDependencies {
  internal static readonly string[] Formats={"flac","mp3","opus","ogg","m4a","mp4","wav","aiff"};
  const string LibrarySha="b1833a41ab1e933f7b006e5db15300b7223bfccc2c3b6689d49a9171dd27de1d";
  const string ProbeSha="df0199f606faa88e9ad192732a7c3987acfb647663534c297772e17730611a08";
  const long ProbeSize=110374912;
  static Assembly trusted;
  static string ProbePath(){
    return TargetLease.LocalPath(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"kairo-tag-deps","ffprobe.exe"));
  }
  static string Hex(byte[] data){return BitConverter.ToString(data).Replace("-","").ToLowerInvariant();}
  internal static void RequireAvailability(){
    if(trusted==null)throw new TagProblem("WRITER_UNAVAILABLE");
    var fi=new FileInfo(ProbePath());
    if(!fi.Exists||fi.Length!=ProbeSize||(fi.Attributes&FileAttributes.ReparsePoint)!=0)
      throw new TagProblem("WRITER_UNAVAILABLE");
  }
  internal static TargetLease OpenProbe(){
    TargetLease held=null;
    try{
      held=new TargetLease(ProbePath(),true,1);
      if(held.Stamp.Length!=(ulong)ProbeSize)throw new TagProblem("WRITER_UNAVAILABLE");
      using(var sha=SHA256.Create()) if(Hex(sha.ComputeHash(held.Stream))!=ProbeSha)throw new TagProblem("WRITER_UNAVAILABLE");
      return held;
    }catch{if(held!=null)held.Dispose();throw new TagProblem("WRITER_UNAVAILABLE");}
  }
  internal static void Register(){
    string baseDir=AppDomain.CurrentDomain.BaseDirectory;
    if(File.Exists(Path.Combine(baseDir,"TagLibSharp.dll"))||
       AppDomain.CurrentDomain.GetAssemblies().Any(a=>a.GetName().Name=="TagLibSharp"))
      throw new TagProblem("WRITER_UNAVAILABLE");
    var path=Path.Combine(baseDir,@"kairo-tag-deps\TagLibSharp.dll");
    byte[] data;
    using(var held=new TargetLease(path,true,1)){
      if(held.Stamp.Length!=500224L)throw new TagProblem("WRITER_UNAVAILABLE");
      data=new byte[500224];int got=0;
      while(got<data.Length){int n=held.Stream.Read(data,got,data.Length-got);if(n==0)throw new TagProblem("WRITER_UNAVAILABLE");got+=n;}
      if(held.Stream.ReadByte()!=-1)throw new TagProblem("WRITER_UNAVAILABLE");
    }
    using(var sha=SHA256.Create())
      if(Hex(sha.ComputeHash(data))!=LibrarySha)throw new TagProblem("WRITER_UNAVAILABLE");
    trusted=Assembly.Load(data);
    if(trusted.GetName().Name!="TagLibSharp")throw new TagProblem("WRITER_UNAVAILABLE");
    AppDomain.CurrentDomain.AssemblyResolve+=(sender,req)=>String.Equals(req.Name,trusted.FullName,StringComparison.Ordinal)?trusted:null;
  }
  internal static bool IsRegistered(Assembly actual){return Object.ReferenceEquals(actual,trusted);}
}
internal static class TagEditorBootstrap {
  [MethodImpl(MethodImplOptions.NoInlining)]
  static int Start(string[] args){
    if(!ReleaseDependencies.IsRegistered(typeof(TagLib.File).Assembly))throw new TagProblem("WRITER_UNAVAILABLE");
    return TagWorker.Run(args);
  }
  static int Main(string[] args){
    try{
      ReleaseDependencies.Register();
      return Start(args);
    }catch{
      Console.WriteLine("{\"status\":\"WRITER_UNAVAILABLE\"}");
      return args.Length==1&&args[0]=="probe"?0:3;
    }
  }
}

