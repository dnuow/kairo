// An optional private Matroska QA stage. Never gives the third-party tool the target path.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Xml;
using System.Xml.Linq;

internal static class MatroskaNativeWriter {
  const int MaxXml=4*1024*1024;
  const string PropSha="85cf5ef92f81e456aa86687e035d8f469b200717aee0555e1c36a8a241fa7883",
    ExtractSha="0d98c59a93bf33842a763cb3d06718c37f4a9cf76c2f1ea08eeea9ca94d3c1f3";
  static string Name(string exe){return Path.Combine(AppDomain.CurrentDomain.BaseDirectory,@"kairo-matroska\"+exe+".exe");}
  internal static bool Available(){
    return Present("mkvpropedit",22484872)&&Present("mkvextract",23676296);
  }
  internal static void RequirePinnedTools(){
    if(!Available())throw new TagProblem("WRITER_UNAVAILABLE");
    using(var prop=Pin("mkvpropedit",PropSha,22484872))
    using(var extractor=Pin("mkvextract",ExtractSha,23676296)){}
  }
  static bool Present(string name,long length){
    try{
      var f=new FileInfo(Name(name));
      return f.Exists&&f.Length==length&&(f.Attributes&FileAttributes.ReparsePoint)==0;
    }catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}
  }
  static void Need(bool b){MatroskaStructure.Need(b);}
  static TargetLease Pin(string exe,string sha,long length){
    TargetLease held=null;
    try{
      held=new TargetLease(Name(exe),true,1);
      if(held.Stamp.Length!=(ulong)length)throw new TagProblem("WRITER_UNAVAILABLE");
      using(var h=SHA256.Create()){
        string found=BitConverter.ToString(h.ComputeHash(held.Stream)).Replace("-","").ToLowerInvariant();
        if(found!=sha)throw new TagProblem("WRITER_UNAVAILABLE");
      }
      return held;
    }catch{if(held!=null)held.Dispose();throw new TagProblem("WRITER_UNAVAILABLE");}
  }
  sealed class PrivateFolder : IDisposable {
    internal readonly string Root;
    readonly string[] files={"before.xml","before-option.json","updated.xml","apply-option.json","after.xml","after-option.json"};
    internal PrivateFolder(){
      string parent=DefaultRoot();
      string candidate=Path.Combine(parent,"kairo-mkv-qa-options-"+Guid.NewGuid().ToString("N"));
      TargetLease.LocalPath(candidate);
      Need(!Directory.Exists(candidate)&&!File.Exists(candidate));
      var acl=new DirectorySecurity();
      using(var current=WindowsIdentity.GetCurrent()){
        acl.SetOwner(current.User);
        acl.SetAccessRuleProtection(true,false);
        acl.AddAccessRule(new FileSystemAccessRule(current.User,FileSystemRights.FullControl,
            InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,PropagationFlags.None,AccessControlType.Allow));
      }
      Directory.CreateDirectory(candidate,acl);
      if((File.GetAttributes(candidate)&FileAttributes.ReparsePoint)!=0)throw new TagProblem("PRESERVATION_UNVERIFIED");
      Root=candidate;
    }
    static string DefaultRoot(){
      var path=Path.GetFullPath(Path.GetTempPath()).TrimEnd('\\');
      for(var d=new DirectoryInfo(path);d!=null&&d.Parent!=null;d=d.Parent)
        Need((d.Attributes&(FileAttributes.Directory|FileAttributes.ReparsePoint))==FileAttributes.Directory);
      return path;
    }
    internal string FileName(string name){Need(files.Contains(name));return Path.Combine(Root,name);}
    public void Dispose(){
      if(Root==null)return;
      if(!Directory.Exists(Root)||Path.GetDirectoryName(Root)!=DefaultRoot()||
           (File.GetAttributes(Root)&FileAttributes.ReparsePoint)!=0)return;
      foreach(var name in files){
        string p=FileName(name);
        try{if(File.Exists(p))File.Delete(p);}catch(IOException){}catch(UnauthorizedAccessException){}
      }
      try{Directory.Delete(Root,false);}catch(IOException){}catch(UnauthorizedAccessException){}
    }
  }
  static void Drain(Stream st) {
    var b=new byte[4096];int n,total=0;
    while((n=st.Read(b,0,b.Length))>0){total+=n;Need(total<=262144);}
  }
  static void Run(TargetLease exe,PrivateFolder privateDir,string options,IEnumerable<string> args){
    var js=new JavaScriptSerializer {MaxJsonLength=MaxXml,RecursionLimit=10};
    File.WriteAllText(privateDir.FileName(options),js.Serialize(args.ToArray()),TagCore.Utf8);
    var spec=new ProcessStartInfo(exe.Path,"@"+options){
      WorkingDirectory=privateDir.Root,UseShellExecute=false,CreateNoWindow=true,
      RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true
    };
    string system=Environment.GetEnvironmentVariable("SystemRoot");
    Need(!String.IsNullOrEmpty(system)&&Directory.Exists(system)&&Path.IsPathRooted(system));
    spec.EnvironmentVariables.Clear();
    spec.EnvironmentVariables["SystemRoot"]=system;spec.EnvironmentVariables["WINDIR"]=system;
    spec.EnvironmentVariables["TEMP"]=privateDir.Root;spec.EnvironmentVariables["TMP"]=privateDir.Root;
    spec.EnvironmentVariables["PATH"]=Path.Combine(system,"System32");
    using(var p=Process.Start(spec)){
      p.StandardInput.Close();
      var a=Task.Factory.StartNew(()=>Drain(p.StandardOutput.BaseStream));
      var b=Task.Factory.StartNew(()=>Drain(p.StandardError.BaseStream));
      var watch=Stopwatch.StartNew();int allowed=WorkerBudget.ProbeMillis();bool ended=false;
      try{
        while(watch.ElapsedMilliseconds<allowed&&!a.IsFaulted&&!b.IsFaulted){if(p.WaitForExit(50)){ended=true;break;}}
        Need(ended&&p.ExitCode==0&&Task.WaitAll(new Task[]{a,b},2000));
      }finally{if(!p.HasExited){p.Kill();p.WaitForExit(2000);}}
    }
  }
  static bool Binary(XElement b){
    Need(!b.HasElements&&b.Attributes().All(a=>a.Name=="format"));
    string format=(string)b.Attribute("format")??"base64";
    string input=String.Concat(b.Value.Where(c=>!Char.IsWhiteSpace(c)));
    if(format=="hex"){Need(input.Length%2==0&&input.All(Uri.IsHexDigit));return true;}
    Need(format=="base64"&&Regex.IsMatch(input,@"\A[A-Za-z0-9+/]*={0,2}\z"));
    Convert.FromBase64String(input);return true;
  }
  static XElement Extract(TargetLease tool,PrivateFolder box,string staged,string xml,string options,bool exists) {
    Run(tool,box,options,new[]{staged,"tags","--parse-fully",xml});
    string p=box.FileName(xml);
    if(!File.Exists(p)){Need(!exists);return new XElement("Tags");}
    Need(new FileInfo(p).Length>0&&new FileInfo(p).Length<=MaxXml);
    string text=TagCore.Utf8.GetString(File.ReadAllBytes(p)).TrimStart('\ufeff');
    text=new Regex("<!DOCTYPE Tags SYSTEM \"matroskatags\\.dtd\"\\s*>").Replace(text,"",1);
    Need(text.IndexOf("<!doctype",StringComparison.OrdinalIgnoreCase)<0&&text.IndexOf("<!entity",StringComparison.OrdinalIgnoreCase)<0);
    using(var input=new StringReader(text))
    using(var reader=XmlReader.Create(input,new XmlReaderSettings {DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,
        MaxCharactersInDocument=MaxXml,MaxCharactersFromEntities=0})){
      var root=XElement.Load(reader,LoadOptions.PreserveWhitespace);
      Need(root.Name=="Tags"&&!root.HasAttributes&&(exists||!root.HasElements));
      int count=0;
      foreach(var n in root.DescendantsAndSelf()){
        Need(++count<=20000&&n.Ancestors().Take(14).Count()<=12&&n.Name.Namespace==XNamespace.None&&
             Regex.IsMatch(n.Name.LocalName,@"\A[A-Za-z0-9]+\z"));
        if(n.Name=="Binary")Binary(n);
        else Need(!n.HasAttributes);
        if(n.HasElements)foreach(var t in n.Nodes().OfType<XText>())Need(String.IsNullOrWhiteSpace(t.Value));
      }
      return root;
    }
  }
  static bool Global(XElement tag){
    Need(tag.Name=="Tag");
    var targets=tag.Elements("Targets").ToArray();
    Need(targets.Length<=1);
    return targets.Length==0||targets[0].Elements().All(x=>x.Name=="TargetTypeValue"&&!x.HasElements&&x.Value=="50");
  }
  static string FrozenValue(XElement x){
    if(x.Name=="Binary"){
      Binary(x);
      string param=(string)x.Attribute("format")??"base64", data=String.Concat(x.Value.Where(c=>!Char.IsWhiteSpace(c)));
      if(param=="hex"){
        var raw=new byte[data.Length/2];
        for(int i=0;i<raw.Length;i++)raw[i]=Byte.Parse(data.Substring(2*i,2),NumberStyles.HexNumber,CultureInfo.InvariantCulture);
        data=Convert.ToBase64String(raw);
      }
      return "Binary="+Convert.ToBase64String(Convert.FromBase64String(data));
    }
    var sub=x.Elements().ToList();
    if(x.Name=="Simple"){
      string[] names={"TagLanguage","TagLanguageIETF","TagLanguageBCP47"};
      var langs=sub.Where(c=>names.Contains(c.Name.LocalName)).ToArray();
      if(langs.All(c=>c.Value=="und"&&!c.HasElements))sub.RemoveAll(c=>names.Contains(c.Name.LocalName));
      sub.RemoveAll(c=>c.Name=="DefaultLanguage"&&c.Value=="1"&&!c.HasElements);
    }
    var content=x.HasElements?String.Concat(sub.Select(y=>FrozenValue(y)).Select(s=>s.Length+":"+s)) : x.Value;
    return x.Name.LocalName+":"+content.Length+":"+content;
  }
  static IEnumerable<string> FrozenTags(XElement root,HashSet<string> edited){
    foreach(var t in root.Elements()){
      if(!Global(t)){yield return "scope/"+FrozenValue(t);continue;}
      var stable=t.Elements().Where(x=>x.Name!="Targets"&&(x.Name!="Simple"||!edited.Contains((string)x.Element("Name")??"")))
          .Select(FrozenValue).ToArray();
      if(stable.Length>0)yield return "global/"+String.Concat(stable.Select(v=>v.Length+":"+v));
    }
  }
  static void Edit(XElement root,IList<TagEdit> edits,HashSet<string> keys){
    var groups=root.Elements().Where(Global).ToArray();
    Need(groups.Length<=1);
    var target=groups.Length==0?new XElement("Tag",new XElement("Targets")):groups[0];
    if(groups.Length==0)root.Add(target);
    foreach(var row in target.Elements("Simple").ToArray()){
      string name=(string)row.Element("Name")??"";
      if(keys.Contains(name))row.Remove();
    }
    foreach(var change in edits)if(!change.clear)
      target.Add(new XElement("Simple",new XElement("Name",change.key),new XElement("String",change.value)));
    if(!target.Elements("Simple").Any()){
      Need(target.Elements().All(x=>x.Name=="Targets"));target.Remove();
    }
  }
  internal static TagSnapshot Snapshot(string path){
    var proof=MatroskaStructure.Measure(path,new HashSet<string>(),false);
    return new TagSnapshot {format="matroska",values=proof.Values};
  }
  internal static void EditStage(string original,string prepared,IList<TagEdit> edits,HashSet<string> keys) {
    Need(Path.GetFileName(prepared).StartsWith("KAIRO-tag-stage-",StringComparison.Ordinal)&&original!=prepared);
    var raw=MatroskaStructure.Measure(original,keys,true);
    using(var prop=Pin("mkvpropedit",PropSha,22484872))
    using(var extractor=Pin("mkvextract",ExtractSha,23676296))
    using(var folder=new PrivateFolder()){
      var before=Extract(extractor,folder,prepared,"before.xml","before-option.json",raw.HasTags);
      var other=new XElement(before);Edit(other,edits,keys);
      var choice=folder.FileName("updated.xml");
      other.Save(choice,SaveOptions.DisableFormatting);
      Need(new FileInfo(choice).Length<=MaxXml);
      var parameters=new List<string>{prepared,"--parse-mode","full","--tags",other.HasElements?"all:updated.xml":"all:"};
      var title=edits.SingleOrDefault(x=>x.key=="TITLE");
      if(title!=null){parameters.Add("--edit");parameters.Add("info");parameters.Add(title.clear?"--delete":"--set");
        parameters.Add(title.clear?"title":"title="+title.value);}
      Run(prop,folder,"apply-option.json",parameters);
      var fresh=MatroskaStructure.Measure(prepared,keys,true);
      Need(MatroskaStructure.Equivalent(raw,fresh));
      var after=Extract(extractor,folder,prepared,"after.xml","after-option.json",fresh.HasTags);
      Need(FrozenTags(before,keys).SequenceEqual(FrozenTags(after,keys)));
      Need(fresh.Title==(title==null?raw.Title:title.clear?null:title.value));
      if(title!=null&&!title.clear){
        var tagged=after.Elements().Where(Global).Elements("Simple")
          .Where(x=>(string)x.Element("Name")=="TITLE").Select(x=>(string)x.Element("String")).ToArray();
        Need(tagged.SequenceEqual(new[]{title.value}));
      }
      TagCore.ValidateReadback(new TagSnapshot{format="matroska",values=raw.Values},
                              new TagSnapshot{format="matroska",values=fresh.Values},edits);
    }
  }
}

