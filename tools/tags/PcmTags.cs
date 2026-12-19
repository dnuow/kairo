
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

internal static partial class TagPreservation {
  sealed class PcmChunk {
    internal string Key;
    internal long Offset;
    internal int Length;
    internal int Total { get { return 8+Length+(Length&1); } }
  }
  static readonly Dictionary<string,string> RiffFields=new Dictionary<string,string>{
    {"INAM","TITLE"},{"IART","ARTIST"},{"IPRD","ALBUM"},{"IPRT","TRACKNUMBER"},{"ITRK","TRACKNUMBER"},{"ICRD","DATE"},{"IGNR","GENRE"}
  };
  static readonly Dictionary<string,string> AiffFields=new Dictionary<string,string>{
    {"NAME","TITLE"},{"AUTH","ARTIST"}
  };
  static readonly Dictionary<string,string> RiffCanonical=new Dictionary<string,string>{
    {"TITLE","INAM"},{"ARTIST","IART"},{"ALBUM","IPRD"},{"TRACKNUMBER","IPRT"},{"DATE","ICRD"},{"GENRE","IGNR"}
  };
  static byte[] SizeBytes(uint n,bool riff){
    return riff?new[]{(byte)n,(byte)(n>>8),(byte)(n>>16),(byte)(n>>24)}:
                 new[]{(byte)(n>>24),(byte)(n>>16),(byte)(n>>8),(byte)n};
  }
  static void Four(Stream f,string s){
    var bytes=Encoding.GetEncoding(28591).GetBytes(s);if(bytes.Length!=4)Fail();f.Write(bytes,0,4);
  }
  static void WriteChunk(Stream f,string key,byte[] body,bool riff){
    Four(f,key);var n=SizeBytes((uint)body.Length,riff);f.Write(n,0,n.Length);
    f.Write(body,0,body.Length);if((body.Length&1)!=0)f.WriteByte(0);
  }
  static List<PcmChunk> Layout(Stream file,bool riff,bool fromLibrary){
    file.Position=0;var h=Read(file,12);
    string id=Name(h,0,4),kind=Name(h,8,4);
    long declared=8L+(riff?LE32(h,4):BE32(h,4));
    if(riff?(id!="RIFF"||kind!="WAVE"):(id!="FORM"||(kind!="AIFF"&&kind!="AIFC")))Fail();
    if(declared>file.Length||declared<12||(!fromLibrary&&declared!=file.Length)||file.Length>1073741824L)Fail();
    var entries=new List<PcmChunk>();
    bool tail=false;
    while(file.Position<file.Length){
      var at=file.Position;
      var ch=Read(file,8);
      string key=Name(ch,0,4);long n=riff?LE32(ch,4):BE32(ch,4);
      if(n>file.Length-file.Position||n>1073741824L||entries.Count>=8192)Fail();
      if(at+n+8L+(n&1)>declared) {
        if(!fromLibrary||at!=declared||tail||!Id3Chunk(key))Fail();
        tail=true;
      }
      entries.Add(new PcmChunk{Key=key,Offset=at,Length=(int)n});
      file.Position+=n+(n&1);
    }
    if(file.Position!=file.Length||entries.Count(e=>Id3Chunk(e.Key))>1)Fail();
    if(riff) {
      if(entries.Count(e=>e.Key=="fmt "&&e.Length>=16)!=1||entries.Count(e=>e.Key=="data"&&e.Length>0)!=1)Fail();
    }else if(entries.Count(e=>e.Key=="COMM"&&e.Length>=18)!=1||entries.Count(e=>e.Key=="SSND"&&e.Length>=8)!=1)Fail();
    return entries;
  }
  static bool Id3Chunk(string key){return String.Equals(key,"id3 ",StringComparison.OrdinalIgnoreCase);}
  static byte[] PcmPayload(Stream f,PcmChunk ch) {
    if(ch.Length>33554432)Fail();
    f.Position=ch.Offset+8;return Read(f,ch.Length);
  }
  static byte[] ReadPcmId3(Stream f,List<PcmChunk> layout,bool authoringLibrary){
    var ch=layout.SingleOrDefault(x=>Id3Chunk(x.Key));if(ch==null)return null;
    var b=PcmPayload(f,ch);
    if(b.Length<10||Name(b,0,3)!="ID3"||b[3]<3||b[3]>4)Fail();
    int expected=10+Sync(b,6), end=expected;
    if(b[5]!=0){
      if(b[3]!=4||b[5]!=16||b.Length<expected+10||Name(b,expected,3)!="3DI")Fail();
      for(int i=3;i<10;i++)if(b[i]!=b[expected+i])Fail();
      end+=10;
      // The footer is tag framing, not a user frame. Confirm it before normalizing.
      b[5]=0;
    }
    if(end>b.Length||b.Length-end>1||(b.Length!=end&&b[end]!=0))Fail();
    Array.Resize(ref b,expected);return b;
  }
  static byte[] GraftPcmId3(byte[] existing,byte[] newer,IList<TagEdit> edits,HashSet<string> changed){
    if(newer==null)Fail();
    byte[] initial=null,offered;
    var before=existing==null?new List<RawFrame>():ReadFrames(new MemoryStream(existing,false),out initial);
    var desired=ReadFrames(new MemoryStream(newer,false),out offered);
    if(offered==null||initial!=null&&offered[3]!=initial[3])Fail();
    var requested=desired.Where(frame=>FrameField(frame.Id,changed)!=null).ToList();
    var emitted=new HashSet<string>(StringComparer.Ordinal);
    var output=new List<RawFrame>();
    foreach(var frame in before){
      var key=FrameField(frame.Id,changed);
      if(key==null)output.Add(frame);
      else if(emitted.Add(key))output.AddRange(requested.Where(w=>FrameField(w.Id,changed)==key));
    }
    foreach(var e in edits)if(emitted.Add(e.key))output.AddRange(requested.Where(w=>FrameField(w.Id,changed)==e.key));
    if(output.Count==0)return null;
    int count=output.Sum(w=>w.Body.Length+w.Lead.Length);if(count>=33554432)Fail();
    var hdr=initial??offered;
    for(int i=0;i<4;i++)hdr[9-i]=(byte)((count>>(7*i))&127);
    using(var dst=new MemoryStream()){
      dst.Write(hdr,0,hdr.Length);
      foreach(var frame in output){
        dst.Write(frame.Lead,0,frame.Lead.Length);
        dst.Write(frame.Body,0,frame.Body.Length);
      }
      return dst.ToArray();
    }
  }
  static bool IsRiffInfo(Stream f,PcmChunk ch){
    if(ch.Key!="LIST"||ch.Length<4)return false;
    f.Position=ch.Offset+8;return Name(Read(f,4),0,4)=="INFO";
  }
  static List<PcmChunk> InfoLayout(byte[] payload){
    if(payload.Length<4||Name(payload,0,4)!="INFO"||payload.Length>1048576)Fail();
    var chunks=new List<PcmChunk>();
    for(int pos=4;pos<payload.Length;){
      if(payload.Length-pos<8||chunks.Count>=4096)Fail();
      var key=Name(payload,pos,4);long n=LE32(payload,pos+4);
      if(n+(n&1)>payload.Length-pos-8)Fail();
      var ch=new PcmChunk{Key=key,Offset=pos,Length=(int)n};
      chunks.Add(ch);pos+=ch.Total;
    }
    return chunks;
  }
  static byte[] ValueBytes(string value){
    var b=TagCore.Utf8.GetBytes(value);
    Array.Resize(ref b,b.Length+1);return b;
  }
  static byte[] RebuildInfo(byte[] payload,Dictionary<string,TagEdit> edits){
    var applied=new HashSet<string>();
    using(var dst=new MemoryStream()){
      Four(dst,"INFO");
      foreach(var child in InfoLayout(payload)){
        string field;TagEdit e;
        if(!RiffFields.TryGetValue(child.Key,out field)||!edits.TryGetValue(field,out e))
          dst.Write(payload,(int)child.Offset,child.Total);
        else if(applied.Add(field)&&!e.clear)WriteChunk(dst,child.Key,ValueBytes(e.value),true);
      }
      foreach(var pair in edits){
        string key;
        if(applied.Add(pair.Key)&&!pair.Value.clear&&RiffCanonical.TryGetValue(pair.Key,out key))
          WriteChunk(dst,key,ValueBytes(pair.Value.value),true);
      }
      return dst.Length==4?null:dst.ToArray();
    }
  }
  static void AddLegacyValue(Dictionary<string,List<string>> store,string field,byte[] data,int at,int limit){
    if(limit>1025)Fail();
    while(limit>0&&data[at+limit-1]==0)--limit;
    if(limit==0)return;
    string value;
    try{value=TagCore.Utf8.GetString(data,at,limit);}
    catch(DecoderFallbackException){value=Encoding.GetEncoding(1252).GetString(data,at,limit);}
    List<string> list;
    if(!store.TryGetValue(field,out list))store[field]=list=new List<string>();
    if(!list.Contains(value,StringComparer.Ordinal))list.Add(value);
  }
  internal static byte[] PcmEmbeddedId3(string path,string family){
    using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete))
       return ReadPcmId3(f,Layout(f,family=="riff",false),false);
  }
  internal static Dictionary<string,List<string>> ReadPcmLegacy(string path,string family){
    var result=new Dictionary<string,List<string>>(StringComparer.Ordinal);
    if(family!="riff"&&family!="aiff")return result;
    bool riff=family=="riff";
    using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      foreach(var chunk in Layout(f,riff,false)){
        if(riff&&IsRiffInfo(f,chunk)){
          byte[] payload=PcmPayload(f,chunk);
          foreach(var child in InfoLayout(payload)){
            string field;if(RiffFields.TryGetValue(child.Key,out field))
              AddLegacyValue(result,field,payload,(int)child.Offset+8,child.Length);
          }
        }else if(!riff){
          string field;if(AiffFields.TryGetValue(chunk.Key,out field))
            AddLegacyValue(result,field,PcmPayload(f,chunk),0,chunk.Length);
        }
      }
    }
    return result;
  }
  sealed class PcmOut {internal PcmChunk Copy; internal string Name;internal byte[] Bytes;}
  internal static void GraftPcmChunks(string original,string prepared,IList<TagEdit> edits,HashSet<string> changed){
    string family=TagCore.Detect(original);if(family!="riff"&&family!="aiff")return;
    bool riff=family=="riff";
    using(var originalFile=new FileStream(original,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      var layout=Layout(originalFile,riff,false);
      byte[] initial=ReadPcmId3(originalFile,layout,false);
      // Render only the selected ID3 frames with TagLibSharp, not its format-level PCM save.
      // Its built-in WAV/AIFF writer also adds deprecated auxiliary chunks or an ID3v2.2 tail.
      byte[] authoredId3=TagCore.RenderPcmEdits(initial==null?(byte)4:initial[3],edits);
      byte[] newId3=GraftPcmId3(initial,authoredId3,edits,changed);
      var wanted=edits.ToDictionary(e=>e.key,StringComparer.Ordinal);
      var plan=new List<PcmOut>();bool originalInfo=false,originalId3=false;
      var aiffSeen=new HashSet<string>();
      foreach(var chunk in layout){
        if(Id3Chunk(chunk.Key)){
          originalId3=true;if(newId3!=null)plan.Add(new PcmOut{Name=chunk.Key,Bytes=newId3});
        }else if(riff&&IsRiffInfo(originalFile,chunk)){
          if(originalInfo)Fail();
          originalInfo=true;
          byte[] payload=PcmPayload(originalFile,chunk);
          var hasTouched=InfoLayout(payload).Any(c=>RiffFields.ContainsKey(c.Key)&&changed.Contains(RiffFields[c.Key]));
          if(hasTouched||wanted.Any(e=>!e.Value.clear&&RiffCanonical.ContainsKey(e.Key))){
             var rebuilt=RebuildInfo(payload,wanted);if(rebuilt!=null)plan.Add(new PcmOut{Name="LIST",Bytes=rebuilt});
          }else plan.Add(new PcmOut{Copy=chunk});
        }else {
          TagEdit edit;string field;
          if(!riff&&AiffFields.TryGetValue(chunk.Key,out field)&&wanted.TryGetValue(field,out edit)){
            if(!aiffSeen.Add(field))Fail();
            if(!edit.clear)plan.Add(new PcmOut{Name=chunk.Key,Bytes=ValueBytes(edit.value)});
          }else plan.Add(new PcmOut{Copy=chunk});
        }
      }
      int at=plan.FindIndex(item=>item.Copy!=null&&item.Copy.Key==(riff?"data":"SSND"));
      if(at<0)Fail();
      // Legacy readers may display only INFO/NAME/AUTH; write the same requested values
      // there when such a standard field exists. The independent ID3 stores the full set.
      if(riff&&!originalInfo){
        var info=RebuildInfo(Encoding.ASCII.GetBytes("INFO"),wanted);
        if(info!=null)plan.Insert(at++,new PcmOut{Name="LIST",Bytes=info});
      }else if(!riff){
        foreach(var pair in AiffFields) {
          TagEdit edit;
          if(!aiffSeen.Contains(pair.Value)&&wanted.TryGetValue(pair.Value,out edit)&&!edit.clear)
            plan.Insert(at++,new PcmOut{Name=pair.Key,Bytes=ValueBytes(edit.value)});
        }
      }
      if(!originalId3&&newId3!=null)plan.Insert(at,new PcmOut{Name=riff?"id3 ":"ID3 ",Bytes=newId3});
      var length=4L+plan.Sum(w=>w.Copy!=null?(long)w.Copy.Total:8L+w.Bytes.Length+(w.Bytes.Length&1));
      if(length>1073741824L)Fail();
      originalFile.Position=0;var header=Read(originalFile,12);
      Buffer.BlockCopy(SizeBytes((uint)length,riff),0,header,4,4);
      using(var stage=new FileStream(prepared,FileMode.Truncate,FileAccess.Write,FileShare.None)){
        stage.Write(header,0,header.Length);
        foreach(var w in plan){
          if(w.Copy!=null){originalFile.Position=w.Copy.Offset;CopyBytes(originalFile,stage,w.Copy.Total);}
          else WriteChunk(stage,w.Name,w.Bytes,riff);
        }
        stage.Flush(true);
      }
    }
  }
}

