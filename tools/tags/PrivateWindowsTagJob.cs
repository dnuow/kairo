// Use a single local ephemeral file for each operation. Windows mpv does not wire stdin_data.
using System;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;
internal sealed class TagJobEnvelope {
  public uint parent {get;set;}
  public string operation {get;set;}
  public TagRequest request {get;set;}
}
internal static class PrivateWindowsTagJob {
  [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
  struct Entry {
    public uint size,usage,pid; public UIntPtr heap; public uint module,threads,parent; public int priority; public uint flags;
    [MarshalAs(UnmanagedType.ByValTStr,SizeConst=260)] public string executable;
  }
  [DllImport("kernel32.dll",SetLastError=true)]
  static extern SafeFileHandle CreateToolhelp32Snapshot(uint flags,uint pid);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern bool Process32FirstW(SafeFileHandle h,ref Entry entry);
  [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
  static extern bool Process32NextW(SafeFileHandle h,ref Entry entry);
  [DllImport("kernel32.dll")]
  static extern uint GetCurrentProcessId();
  static uint Parent(){
    using(var snap=CreateToolhelp32Snapshot(2,0)){
      if(snap.IsInvalid)return 0;
      var entry=new Entry{size=(uint)Marshal.SizeOf(typeof(Entry))};
      if(!Process32FirstW(snap,ref entry))return 0;
      uint me=GetCurrentProcessId(),parent=0;
      do{if(entry.pid==me){parent=entry.parent;break;}}while(Process32NextW(snap,ref entry));
      if(parent==0)return 0;
      if(!Process32FirstW(snap,ref entry))return 0;
      do{if(entry.pid==parent)return String.Equals(entry.executable,"mpv.exe",StringComparison.OrdinalIgnoreCase)?parent:0;}while(Process32NextW(snap,ref entry));
      return 0;
    }
  }
  static void VerifyJobAcl(string path){
    using(var user=WindowsIdentity.GetCurrent()){
      var acl=File.GetAccessControl(path,AccessControlSections.Access|AccessControlSections.Owner);
      var entries=acl.GetAccessRules(true,true,typeof(SecurityIdentifier));
      if(!acl.AreAccessRulesProtected||!Object.Equals(acl.GetOwner(typeof(SecurityIdentifier)),user.User)||entries.Count!=1)
        throw new TagProblem("INVALID_REQUEST");
      var rule=entries[0] as FileSystemAccessRule;
      if(rule==null||rule.IsInherited||rule.AccessControlType!=AccessControlType.Allow||
         !Object.Equals(rule.IdentityReference,user.User))throw new TagProblem("INVALID_REQUEST");
    }
  }
  static void Require(bool good){if(!good)throw new TagProblem("INVALID_REQUEST");}
  internal static TagRequest Consume(string verb,string id,JavaScriptSerializer serializer){
    Require(id!=null&&id.Length==32&&id.All(c=>(c>='0'&&c<='9')||(c>='a'&&c<='f')));
    var p=Path.Combine(Path.GetTempPath(),"KAIRO-Tags-Job-"+id+".request");
    try{
      using(var request=new TargetLease(p,true,1,true)){
        VerifyJobAcl(p);
        var length=request.Stamp.Length;
        var created=((long)request.Stamp.CreatedHigh<<32)|request.Stamp.CreatedLow;
        var age=DateTime.UtcNow-DateTime.FromFileTimeUtc(created);
        Require(length>=16&&length<=20480&&age>=TimeSpan.FromSeconds(-3)&&age<TimeSpan.FromSeconds(30));
        var data=new byte[(int)length];int n=0;
        while(n<data.Length){int k=request.Stream.Read(data,n,data.Length-n);Require(k>0);n+=k;}
        Require(request.Stream.ReadByte()==-1);
        var value=serializer.Deserialize<TagJobEnvelope>(TagCore.Utf8.GetString(data));
        uint parent=Parent();
        Require(value!=null&&value.operation==verb&&value.request!=null&&parent!=0&&value.parent==parent);
        request.ConsumeJob();
        return value.request;
      }
    }catch{throw new TagProblem("INVALID_REQUEST");}
  }
}

