// Same-volume Windows publication candidate. No unsupported fallback is enabled.
using System;
using System.IO;
using System.Security.Cryptography;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Generic;
using System.Linq;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

internal sealed class TargetLease : IDisposable {
  const uint Read=0x80000000, ReadAttr=0x80, Delete=0x10000, Reparse=0x200000, Dir=0x2000000;
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern SafeFileHandle CreateFileW(string path,uint access,uint share,IntPtr sec,uint disposition,uint flags,IntPtr template);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool GetFileInformationByHandle(SafeFileHandle h,out Info info);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern uint GetLongPathNameW(string path,StringBuilder name,uint size);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern uint GetFinalPathNameByHandleW(SafeFileHandle h,StringBuilder name,uint size,uint flags);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern IntPtr FindFirstStreamW(string p,int level,out StreamData data,uint flags);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern bool FindNextStreamW(IntPtr h,out StreamData data);
  [DllImport("kernel32.dll",SetLastError=true)] static extern bool FindClose(IntPtr h);
  [DllImport("kernel32.dll",SetLastError=true)]
  static extern bool SetFileInformationByHandle(SafeFileHandle h,int cls,byte[] buffer,uint size);
  [StructLayout(LayoutKind.Sequential)] internal struct Info {
    internal uint Attr,CreatedLow,CreatedHigh,AccessLow,AccessHigh,WriteLow,WriteHigh,Volume,SizeHigh,SizeLow,Links,IdHigh,IdLow;
    internal string Identity {get{return Volume.ToString("x8")+IdHigh.ToString("x8")+IdLow.ToString("x8");}}
    internal ulong Length {get{return ((ulong)SizeHigh<<32)|SizeLow;}}
  }
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
  struct StreamData { internal long Size; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=296)] internal string Name; }
  readonly List<SafeFileHandle> parents=new List<SafeFileHandle>();
  internal readonly FileStream Stream;
  internal readonly Info Stamp;
  internal readonly string Path;
  internal static SafeFileHandle Open(string p,uint access,uint share,uint flags) {
    var h=CreateFileW(p,access,share,IntPtr.Zero,3,flags,IntPtr.Zero);
    if(!h.IsInvalid)return h;
    int e=Marshal.GetLastWin32Error();h.Dispose();
    throw new TagProblem((e==32||e==33)?"FILE_BUSY":(e==5?"FILE_READ_ONLY":"STALE_FILE"));
  }
  static Info Describe(SafeFileHandle h) {Info data;if(!GetFileInformationByHandle(h,out data))throw new TagProblem("STALE_FILE");return data;}
  static void CanonicalHandle(SafeFileHandle h,string p) {
    var s=new StringBuilder(512);
    uint n=GetFinalPathNameByHandleW(h,s,(uint)s.Capacity,0);
    if(n==0||n>=s.Capacity)throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
    string final=s.ToString();
    var plain=final.StartsWith(@"\\?\",StringComparison.Ordinal)?final.Substring(4):final;
    if(!String.Equals(plain,p,StringComparison.OrdinalIgnoreCase))throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
  }
  static void NoExtraStreams(string p) {
    StreamData data;
    IntPtr h=FindFirstStreamW(p,0,out data,0);
    if(h==new IntPtr(-1))throw new TagProblem("PRESERVATION_UNVERIFIED");
    try {
      if(data.Name!="::$DATA")throw new TagProblem("PRESERVATION_UNVERIFIED");
      if(FindNextStreamW(h,out data)||Marshal.GetLastWin32Error()!=38)throw new TagProblem("PRESERVATION_UNVERIFIED");
    }finally{FindClose(h);}
  }
  internal static string LocalPath(string p) {
    if(String.IsNullOrEmpty(p)||p.Length<6||p.Length>210||p[1]!=':'||(p[2]!='\\'&&p[2]!='/')||
       p.Substring(2).IndexOfAny(new[]{':','*','?','<','>','|','"'})>=0||p.Any(Char.IsControl))
      throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
    p=p.Replace('/','\\');
    if(p.Substring(3).Split('\\').Any(s=>s.Length==0||s== "."||s==".."||s.EndsWith(".",StringComparison.Ordinal)||s.EndsWith(" ",StringComparison.Ordinal)))
      throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
    // GetTempPath can contain an 8.3 account name. Expand it before the
    // lexical and handle comparisons; each parent is still checked for links.
    if(p.IndexOf('~')>=0){
      var name=new StringBuilder(512);
      uint n=GetLongPathNameW(p,name,(uint)name.Capacity);
      if(n==0||n>210)throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
      p=name.ToString();
    }
    var full=System.IO.Path.GetFullPath(p);
    var drive=new DriveInfo(System.IO.Path.GetPathRoot(full));
    if(!String.Equals(full,p,StringComparison.OrdinalIgnoreCase)||drive.DriveType!=DriveType.Fixed||
       !String.Equals(drive.DriveFormat,"NTFS",StringComparison.OrdinalIgnoreCase))throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
    return full;
  }
  static void Ownership(string p) {
    var acl=File.GetAccessControl(p,AccessControlSections.Owner);
    using(var identity=WindowsIdentity.GetCurrent())
      if(!Object.Equals(acl.GetOwner(typeof(SecurityIdentifier)),identity.User))throw new TagProblem("FILE_READ_ONLY");
  }
  internal readonly string EditBlock;
  // Media permissions are determined by Windows. Unlike our private requests
  // and executable dependencies, a music file can belong to a different user.
  // Probe before taking the read lease, which deliberately excludes writers.
  static string CheckMediaAccess(string path, out string identity) {
    identity=null;
    try {
      using(var h=Open(path,(uint)FileSystemRights.WriteData|ReadAttr|Delete,7,Reparse)) {
        CanonicalHandle(h,path);
        identity=Describe(h).Identity;
        return null;
      }
    }catch(TagProblem e){
      if(e.Status=="FILE_READ_ONLY"||e.Status=="FILE_BUSY")return e.Status;
      throw;
    }
  }
  internal TargetLease(string input,bool verifySource,uint sharing=5,bool requestJob=false,long sizeLimit=1073741824L,
                       string oversizeStatus="UNSUPPORTED_FORMAT",bool media=false) {
    Path=LocalPath(input);
    try {
      if(verifySource){
        var dir=System.IO.Path.GetDirectoryName(Path);
        while(dir!=null && dir.Length>3) {
          var h=Open(dir,ReadAttr,3,Reparse|Dir);
          parents.Add(h);
          CanonicalHandle(h,dir);
          if((Describe(h).Attr&(uint)FileAttributes.ReparsePoint)!=0)throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
          dir=System.IO.Path.GetDirectoryName(dir);
        }
      }
      string checkedId=null;
      if(media)EditBlock=CheckMediaAccess(Path,out checkedId);
      var file=Open(Path,Read|(requestJob?Delete:0),sharing,Reparse);
      try {
        CanonicalHandle(file,Path);Stamp=Describe(file);
        uint unsupported=(uint)(FileAttributes.Directory|FileAttributes.ReparsePoint|FileAttributes.Offline|FileAttributes.Encrypted|FileAttributes.Device|FileAttributes.System);
        if((Stamp.Attr&unsupported)!=0||Stamp.Links!=1)throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
        if(checkedId!=null&&checkedId!=Stamp.Identity)throw new TagProblem("STALE_FILE");
        if((Stamp.Attr&(uint)FileAttributes.ReadOnly)!=0){
          if(!media)throw new TagProblem("FILE_READ_ONLY");
          EditBlock="FILE_READ_ONLY";
        }
        if(Stamp.Length<16)throw new TagProblem("UNSUPPORTED_FORMAT");
        if(Stamp.Length>(ulong)sizeLimit)throw new TagProblem(oversizeStatus);
        if(verifySource){if(!media)Ownership(Path);NoExtraStreams(Path);}
        Stream=new FileStream(file,FileAccess.Read,65536,false);
      }catch{file.Dispose();throw;}
    }catch{Dispose();throw;}
  }
  internal static string ReadIdentity(string path){
    using(var h=Open(path,ReadAttr,7,Reparse))return Describe(h).Identity;
  }
  internal void ConsumeJob(){
    if(!SetFileInformationByHandle(Stream.SafeFileHandle,4,new byte[]{1},1))
      throw new TagProblem("INVALID_REQUEST");
  }
  internal string Fingerprint(){
    Stream.Position=0;
    using(var h=SHA256.Create()){
      string hex=BitConverter.ToString(h.ComputeHash(Stream)).Replace("-","").ToLowerInvariant();
      return Stamp.Identity+"-"+hex;
    }
  }
  internal static void DeleteOwned(string path,string expectedId){
    using(var h=Open(path,Delete|ReadAttr,7,Reparse)){
      CanonicalHandle(h,path);
      if(Describe(h).Identity!=expectedId||!SetFileInformationByHandle(h,4,new byte[]{1},1))
        throw new TagProblem("REOPEN_TO_VERIFY");
    }
  }
  internal void AssertName(){
    if(ReadIdentity(Path)!=Stamp.Identity)throw new TagProblem("STALE_FILE");
  }
  public void Dispose(){
    if(Stream!=null)Stream.Dispose();
    foreach(var h in parents)h.Dispose();
    parents.Clear();
  }
}

internal sealed class PublishReply {
  public string status {get;set;}
  public string edit_block {get;set;}
  public string recovery_name {get;set;}
}
internal static class TagPublication {
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern bool ReplaceFileW(string target,string candidate,string backup,uint flags,IntPtr ex,IntPtr data);
  static string ProbeToken(string path,long sizeLimit) {
    try {using(var lease=new TargetLease(path,false,5,false,sizeLimit))return lease.Fingerprint();}
    catch(TagProblem){return null;}catch(IOException){return null;}
  }
  internal static PublishReply Replace(TargetLease original,string preparedPath,string preparedId,string guardedPreimage,string readyCandidate,long sizeLimit=1073741824L){
    if(System.IO.Path.GetDirectoryName(original.Path)!=System.IO.Path.GetDirectoryName(preparedPath))
        throw new TagProblem("REMOTE_OR_UNSAFE_PATH");
    // Unique helper-owned recovery name. Never a source or a user-supplied path.
    string file="KAIRO-tag-recovery-"+Guid.NewGuid().ToString("N")+".bak";
    string backup=System.IO.Path.Combine(System.IO.Path.GetDirectoryName(original.Path),file);
    if(File.Exists(backup))throw new TagProblem("STALE_FILE");
    original.AssertName();
    if(TargetLease.ReadIdentity(preparedPath)!=preparedId)throw new TagProblem("STALE_FILE");
    bool accepted=ReplaceFileW(original.Path,preparedPath,backup,0,IntPtr.Zero,IntPtr.Zero);
    int error=accepted?0:Marshal.GetLastWin32Error();
    // Read every possible named output. A failed ReplaceFileW is not assumed to be a no-op.
    string visible=ProbeToken(original.Path,sizeLimit), archived=ProbeToken(backup,sizeLimit);
    if(accepted&&visible==readyCandidate&&archived==guardedPreimage){
      try{TargetLease.DeleteOwned(backup,original.Stamp.Identity);}
      catch(TagProblem){return new PublishReply{status="COMMITTED_EXACT_BYTES",recovery_name=file};}
      return new PublishReply{status="COMMITTED_EXACT_BYTES"};
    }
    if(!accepted&&visible==guardedPreimage&&archived==null&&!File.Exists(backup)){
      return new PublishReply{status=error==32||error==33?"FILE_BUSY":error==5?"FILE_READ_ONLY":"PRESERVATION_UNVERIFIED"};
    }
    if(!File.Exists(original.Path)&&archived==guardedPreimage){
      // File.Move does not replace a destination appearing during recovery.
      try{File.Move(backup,original.Path);}
      catch(IOException){return new PublishReply{status="REOPEN_TO_VERIFY",recovery_name=file};}
      if(ProbeToken(original.Path,sizeLimit)==guardedPreimage)return new PublishReply{status="PRESERVATION_UNVERIFIED"};
    }
    // A competing ordinary rename may change the displaced object despite the lease.
    // Keep every available copy on an ambiguous result; no blind retry or overwrite.
    return new PublishReply{status="REOPEN_TO_VERIFY",recovery_name=File.Exists(backup)?file:null};
  }
}
internal sealed class TagRequest {
  public string path {get;set;}
  public string file_token {get;set;}
  public List<TagEdit> changes {get;set;}
}
internal sealed class TagReply {
  public string status {get;set;}
  public string protocol {get;set;}
  public string[] formats {get;set;}
  public string file_token {get;set;}
  public string format {get;set;}
  public string transport {get;set;}
  public string edit_block {get;set;}
  public string recovery_name {get;set;}
  public Dictionary<string,string[]> values {get;set;}
}
internal static class TagWorker {
  static readonly JavaScriptSerializer Wire=new JavaScriptSerializer {MaxJsonLength=274432,RecursionLimit=10};
  static string BoundReply(TagReply reply){
    string body=Wire.Serialize(reply);
    if(TagCore.Utf8.GetByteCount(body)>270*1024)throw new TagProblem("PRESERVATION_UNVERIFIED");
    return body;
  }
  static TagReply Handle(string operation,TagRequest request){
    ReleaseDependencies.RequireAvailability();
    if(operation=="probe")return new TagReply{status="READY",protocol="kairo-atomic-tags-v1",
      transport="win-private-job-v1",formats=MatroskaNativeWriter.Available()
         ?ReleaseDependencies.Formats.Concat(new[]{"mkv","mka","webm"}).ToArray():ReleaseDependencies.Formats};
    if(request==null)throw new TagProblem("INVALID_REQUEST");
    var p=TargetLease.LocalPath(request.path);
    var extension=System.IO.Path.GetExtension(p).TrimStart('.').ToLowerInvariant();
    bool mkv=extension=="mkv"||extension=="mka"||extension=="webm";
    if(!mkv&&!ReleaseDependencies.Formats.Contains(extension))throw new TagProblem("UNSUPPORTED_FORMAT");
    if(operation!="inspect"&&operation!="commit")throw new TagProblem("INVALID_REQUEST");
    if(mkv){
      WorkerBudget.Begin(420000,90000);
      MatroskaNativeWriter.RequirePinnedTools();
    }
    long max=mkv?MatroskaStructure.MaxMedia:1073741824L;
    using(var original=new TargetLease(p,true,5,false,max,mkv?"MATROSKA_FILE_TOO_LARGE":"UNSUPPORTED_FORMAT",media:true)){
      if(operation=="commit"&&original.EditBlock!=null)throw new TagProblem(original.EditBlock);
      WorkerBudget.BeforePublish();
      string identity=original.Fingerprint();
      if(operation=="commit"&&identity!=request.file_token)throw new TagProblem("STALE_FILE");
      var before=TagCore.Snapshot(p);
      original.AssertName();
      if(operation=="inspect")return new TagReply{status="OK",file_token=identity,format=before.format,values=before.values,edit_block=original.EditBlock};
      var changed=TagCore.Validate(request.changes);
      using (var probe=ReleaseDependencies.OpenProbe()){
        return CommitPrepared(p,request,original,identity,before,changed,probe.Path);
      }
    }
  }
  static FileStream OpenPrivateStage(string stage){
    var security=new FileSecurity();
    using(var identity=WindowsIdentity.GetCurrent()){
       security.SetOwner(identity.User);
       security.SetAccessRuleProtection(true,false);
       security.AddAccessRule(new FileSystemAccessRule(identity.User,FileSystemRights.FullControl,AccessControlType.Allow));
    }
    return new FileStream(stage,FileMode.CreateNew,FileSystemRights.FullControl,FileShare.Read,65536,FileOptions.None,security);
  }
  static TagReply CommitPrepared(string p,TagRequest request,TargetLease original,string identity,TagSnapshot before,HashSet<string> changed,string ffprobe){
      WorkerBudget.BeforePublish();
      string stagePath=System.IO.Path.Combine(System.IO.Path.GetDirectoryName(p),
        "KAIRO-tag-stage-"+Guid.NewGuid().ToString("N")+System.IO.Path.GetExtension(p));
      string stageIdentity=null; bool preserve=false;
      try{
        original.Stream.Position=0;
        using(var stage=before.format=="matroska"?OpenPrivateStage(stagePath):new FileStream(stagePath,FileMode.CreateNew,FileAccess.Write,FileShare.Read)){
          stageIdentity=TargetLease.ReadIdentity(stagePath);
          original.Stream.CopyTo(stage);stage.Flush(true);
        }
        original.AssertName();
        if(before.format=="matroska")MatroskaNativeWriter.EditStage(p,stagePath,request.changes,changed);
        else {
        TagCore.EditStage(stagePath,request.changes);
        TagPreservation.GraftFlac(p,stagePath,request.changes,changed);
        TagPreservation.GraftMp3Frames(p,stagePath,changed);
        TagPreservation.GraftMp4Handler(p,stagePath);
        TagPreservation.GraftVorbisPage(p,stagePath);
        TagPreservation.GraftPcmChunks(p,stagePath,request.changes,changed);
        }
        var after=TagCore.Snapshot(stagePath);
        TagCore.ValidateReadback(before,after,request.changes);
        BoundReply(new TagReply{status="COMMITTED_EXACT_BYTES",values=after.values});
        string fresh;
        // Hold both files against ordinary writers for the expensive verification.
        long sizeLimit=before.format=="matroska"?MatroskaStructure.MaxMedia+MatroskaStructure.MaxGrowth:1073741824L;
        using(var isolatedPrepared=new TargetLease(stagePath,false,5,false,sizeLimit)){
          TagPreservation.Verify(p,stagePath,before.format,changed,ffprobe);
          original.AssertName();
          if(original.Fingerprint()!=identity||isolatedPrepared.Stamp.Identity!=stageIdentity)throw new TagProblem("STALE_FILE");
          fresh=isolatedPrepared.Fingerprint();
        }
        // ReplaceFileW opens the replacement without sharing. The stage must
        // be closed for this call; verify its identity immediately before publication
        // and its entire content immediately after, keeping the displaced preimage.
        WorkerBudget.BeforePublish();
        var result=TagPublication.Replace(original,stagePath,stageIdentity,identity,fresh,sizeLimit);
        preserve=result.status=="REOPEN_TO_VERIFY";
        return new TagReply{status=result.status,recovery_name=result.recovery_name,
          values=result.status=="COMMITTED_EXACT_BYTES"?after.values:null};
      }finally{
        if(stageIdentity!=null&&!preserve&&File.Exists(stagePath)){
          try{TargetLease.DeleteOwned(stagePath,stageIdentity);}catch(TagProblem){}
        }
      }
  }
  internal static int Run(string[] a){
    TagReply result;
    var requestReader=new JavaScriptSerializer {MaxJsonLength=20480,RecursionLimit=10};
    try{
      Console.OutputEncoding=TagCore.Utf8;
      WorkerBudget.Begin();
      TagRequest request=null;
      ReleaseDependencies.RequireAvailability();
      if(a.Length==1&&a[0]=="probe"){}
      else if(a.Length==2&&(a[0]=="inspect"||a[0]=="commit"))
        request=PrivateWindowsTagJob.Consume(a[0],a[1],requestReader);
      else throw new TagProblem("INVALID_REQUEST");
      result=Handle(a[0],request);
    }catch(TagProblem e){result=new TagReply{status=e.Status};}
     catch(UnauthorizedAccessException){result=new TagReply{status="FILE_READ_ONLY"};}
     catch(TagLib.UnsupportedFormatException){result=new TagReply{status="UNSUPPORTED_FORMAT"};}
     catch(TagLib.CorruptFileException){result=new TagReply{status="PRESERVATION_UNVERIFIED"};}
     catch(Exception){result=new TagReply{status="PRESERVATION_UNVERIFIED"};}
    try {Console.WriteLine(BoundReply(result));}
    catch {Console.WriteLine("{\"status\":\"REOPEN_TO_VERIFY\"}");return 3;}
    return result.status=="OK"||result.status=="COMMITTED_EXACT_BYTES"||a.Length==1&&a[0]=="probe"?0:3;
  }
}
internal static class WorkerBudget {
  static System.Diagnostics.Stopwatch opened;
  static int duration,probeWindow;
  internal static void Begin(int max=90000,int probe=30000){duration=max;probeWindow=probe;opened=System.Diagnostics.Stopwatch.StartNew();}
  static long Remaining(){return opened==null?0:duration-opened.ElapsedMilliseconds;}
  internal static void BeforePublish(){if(Remaining()<1)throw new TagProblem("WORKER_TIMED_OUT");}
  internal static int ProbeMillis(){
    BeforePublish();
    return (int)Math.Min((long)probeWindow,Remaining());
  }
}

