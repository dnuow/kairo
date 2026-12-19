// Conservative EBML proof for known-size, seekable local Matroska/WebM layouts.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;

internal sealed class MatroskaProof {
  internal string Header, Title;
  internal bool HasTags;
  internal List<string> Preserved=new List<string>();
  internal List<string> Info=new List<string>();
  internal List<string> Tags=new List<string>();
  internal Dictionary<string,string[]> Values;
}
internal static class MatroskaStructure {
  const uint Header=0x1A45DFA3,Segment=0x18538067,SeekHead=0x114D9B74,Info=0x1549A966,
    Tracks=0x1654AE6B,Cluster=0x1F43B675,Cues=0x1C53BB6B,Attachments=0x1941A469,
    Chapters=0x1043A770,Tags=0x1254C367,Void=0xEC,Crc=0xBF,DocType=0x4282,Title=0x7BA9,
    Tag=0x7373,Targets=0x63C0,Simple=0x67C8,Name=0x45A3,TypeValue=0x68CA,
    Language=0x447A,Ietf=0x447B,Default=0x4484,TagString=0x4487,Seek=0x4DBB,SeekId=0x53AB,SeekPosition=0x53AC;
  const int MaxTree=200000,MaxTag=4*1024*1024;
  internal const long MaxMedia=2L*1024*1024*1024,MaxGrowth=MaxTag;
  static readonly uint[] Protected={Tracks,Cluster,Cues,Attachments,Chapters};
  static readonly uint[] TopLevel=Protected.Concat(new[]{SeekHead,Info,Tags,Void}).ToArray();
  static readonly uint[] SegmentsUnknown={0x3CB923,0x3EB923,0x3C83AB,0x3E83BB};
  internal static readonly Dictionary<string,string[]> Additional=new Dictionary<string,string[]> {
    {"ALBUMARTIST",new[]{"ALBUM_ARTIST"}},{"TRACKNUMBER",new[]{"TRACK","TRACK_NUMBER","PART_NUMBER"}},
    {"DISCNUMBER",new[]{"DISC","DISC_NUMBER","DISKNUMBER"}},{"DATE",new[]{"YEAR","DATE_RELEASED","DATE_RECORDED"}}
  };
  static readonly uint[] CrcTable=MakeTable();
  static uint[] MakeTable(){
    var table=new uint[256];
    for(uint i=0;i<table.Length;i++){
      uint n=i;
      for(int j=0;j<8;j++)n=(n&1)!=0?0xedb88320u^(n>>1):n>>1;
      table[i]=n;
    }
    return table;
  }
  internal static void Need(bool condition,string status="PRESERVATION_UNVERIFIED"){
    if(!condition)throw new TagProblem(status);
  }
  sealed class Node {
    internal uint Id;
    internal long At,Data,End;
  }
  sealed class Doc : IDisposable {
    readonly FileStream fs;
    int seen,tagNodes;
    internal Doc(string p){
      fs=new FileStream(p,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete);
      try{Need(fs.Length>=8&&fs.Length<=MaxMedia+MaxGrowth,"MATROSKA_FILE_TOO_LARGE");}catch{fs.Dispose();throw;}
    }
    public void Dispose(){fs.Dispose();}
    ulong Vint(long limit,bool id){
      Need(fs.Position<limit);
      int first=fs.ReadByte();Need(first>0);
      int count=1,mask=128;
      while((first&mask)==0){count++;mask>>=1;Need(mask!=0);}
      Need(count<=(id?4:8)&&fs.Position+count-1<=limit);
      ulong val=(ulong)(id?first:first&(mask-1));
      for(int i=1;i<count;i++){int b=fs.ReadByte();Need(b>=0);val=(val<<8)|(ulong)(uint)b;}
      if(!id)Need(val!=((1UL<<(7*count))-1),"UNSUPPORTED_FORMAT");
      return val;
    }
    List<Node> Children(long start,long end){
      var list=new List<Node>();long p=start;
      while(p<end){
        fs.Position=p;var id=(uint)Vint(end,true);ulong length=Vint(end,false);long data=fs.Position;
        Need(length<=(ulong)(end-data)&&++seen<=MaxTree);
        long after=data+(long)length;list.Add(new Node{Id=id,At=p,Data=data,End=after});p=after;
      }
      Need(p==end);return list;
    }
    byte[] Bytes(Node n,int cap=MaxTag){
      long len=n.End-n.Data;Need(len>=0&&len<=cap);
      var buffer=new byte[(int)len];int g=0;fs.Position=n.Data;
      while(g<buffer.Length){int a=fs.Read(buffer,g,buffer.Length-g);Need(a>0);g+=a;}
      return buffer;
    }
    static ulong Int(byte[] b){
      Need(b.Length>0&&b.Length<=8);
      ulong x=0;foreach(byte v in b)x=(x<<8)|v;return x;
    }
    string Text(Node n,int cap=1024,bool padded=false){
      byte[] raw=Bytes(n,cap);int size=raw.Length;
      if(padded)while(size>0&&raw[size-1]==0)size--;
      Need(!raw.Take(size).Contains((byte)0));
      return TagCore.Utf8.GetString(raw,0,size);
    }
    string Hash(long start,long end){
      using(var h=SHA256.Create()){
        fs.Position=start;long left=end-start;var buf=new byte[65536];
        while(left>0){int k=fs.Read(buf,0,(int)Math.Min(left,buf.Length));Need(k>0);h.TransformBlock(buf,0,k,buf,0);left-=k;}
        h.TransformFinalBlock(new byte[0],0,0);return Convert.ToBase64String(h.Hash);
      }
    }
    List<Node> Scoped(Node n){
      var rows=Children(n.Data,n.End);
      var crc=rows.Where(x=>x.Id==Crc).ToArray();
      if(crc.Length>0){
        Need(crc.Length==1&&Object.ReferenceEquals(crc[0],rows[0]));
        var contents=Bytes(crc[0],4);Need(contents.Length==4);
        uint c=0xffffffffu;
        ulong expect=(ulong)contents[0]|((ulong)contents[1]<<8)|((ulong)contents[2]<<16)|((ulong)contents[3]<<24);
        fs.Position=crc[0].End;long left=n.End-fs.Position;var data=new byte[65536];
        while(left>0){int k=fs.Read(data,0,(int)Math.Min(left,data.Length));Need(k>0);for(int j=0;j<k;j++)c=CrcTable[(c^data[j])&255]^(c>>8);left-=k;}
        Need((c^0xffffffffu)==expect);
      }
      return rows.Where(x=>x.Id!=Crc&&x.Id!=Void).ToList();
    }
    static string Key(uint id,string value){return id.ToString("x")+":"+value.Length+":"+value;}
    static string Join(IEnumerable<string> fields){return String.Concat(fields.Select(x=>x.Length+":"+x));}
    static bool ApprovedText(string v){return !String.IsNullOrWhiteSpace(v)&&TagCore.Utf8.GetByteCount(v)<=1024&&!v.Any(Char.IsControl);}
    sealed class Field {
      internal string Name,Text,Sig;
      internal bool Plain;
    }
    Field FieldOf(Node node,int depth){
      Need(depth<=10&&++tagNodes<=20000);
      var rows=Scoped(node);
      var names=rows.Where(x=>x.Id==Name).ToArray();
      Need(names.Length==1);
      var langs=rows.Where(x=>x.Id==Language||x.Id==Ietf).ToArray();
      Need(langs.Length<=2&&langs.Select(x=>x.Id).Distinct().Count()==langs.Length);
      bool defaultLang=langs.All(x=>Text(x,MaxTag,true)=="und");
      string name=Text(names[0],MaxTag,true);var attrs=new List<string>();var kinds=new List<uint>();string txt=null;
      foreach(var x in rows){
        if(x.Id==Simple){kinds.Add(x.Id);attrs.Add(Key(x.Id,FieldOf(x,depth+1).Sig));}
        else if((x.Id==Language||x.Id==Ietf)&&defaultLang){}
        else if(x.Id==Default&&Int(Bytes(x,8))==1){}
        else if(x.Id==Name||x.Id==TagString){
          string plain=Text(x,MaxTag,true);if(x.Id==TagString)txt=plain;
          attrs.Add(Key(x.Id,plain));kinds.Add(x.Id);
        }else{attrs.Add(Key(x.Id,Convert.ToBase64String(Bytes(x))));kinds.Add(x.Id);}
      }
      return new Field{Name=name,Text=txt,Sig=Join(attrs),Plain=kinds.Count==2&&kinds.Contains(Name)&&kinds.Contains(TagString)};
    }
    void MeasureTags(Node node,MatroskaProof outp,HashSet<string> edited,Dictionary<string,List<string>> values){
      if(node==null)return;
      Need(node.End-node.Data<=MaxTag);
      bool globalSeen=false;
      foreach(var tag in Scoped(node)){
        Need(tag.Id==Tag);
        var rows=Scoped(tag);var targets=rows.Where(x=>x.Id==Targets).ToArray();
        Need(targets.Length<=1);
        var target=targets.Length==0?new List<Node>():Scoped(targets[0]);
        var signature=target.Where(x=>x.Id!=TypeValue||Int(Bytes(x,8))!=50)
          .Select(x=>Key(x.Id,Convert.ToBase64String(Bytes(x)))).ToList();
        bool global=signature.Count==0;
        if(global){Need(!globalSeen);globalSeen=true;}
        var rowsProof=new List<string>();
        foreach(var row in rows.Where(x=>x.Id!=Targets)){
          if(row.Id!=Simple){rowsProof.Add(Key(row.Id,Convert.ToBase64String(Bytes(row))));continue;}
          var field=FieldOf(row,0);
          if(global&&values.ContainsKey(field.Name)){
            Need(field.Plain&&ApprovedText(field.Text)&&values[field.Name].Count<32);
            values[field.Name].Add(field.Text);
          }
          if(global&&edited.Contains(field.Name)){Need(field.Plain);continue;}
          if(global&&edited.Any(k=>field.Name!=k&&
            (field.Name.Equals(k,StringComparison.OrdinalIgnoreCase)||(Additional.ContainsKey(k)&&Additional[k].Contains(field.Name,StringComparer.OrdinalIgnoreCase)))))
            Need(false);
          rowsProof.Add(Key(row.Id,field.Sig));
        }
        if(!global||rowsProof.Count>0)outp.Tags.Add(Join(signature)+"/"+Join(rowsProof));
      }
    }
    internal MatroskaProof Measure(string path,HashSet<string> edited,bool digest){
      var top=Children(0,fs.Length);
      Need(top.Count==2&&top[0].Id==Header&&top[1].Id==Segment,"UNSUPPORTED_FORMAT");
      string ext=Path.GetExtension(path).ToLowerInvariant(), expected=ext==".webm"?"webm":"matroska";
      var kinds=Scoped(top[0]).Where(x=>x.Id==DocType).ToArray();
      Need(kinds.Length==1&&Text(kinds[0],32)==expected,"UNSUPPORTED_FORMAT");
      var seg=top[1];var rows=Children(seg.Data,seg.End);
      Need(rows.All(x=>TopLevel.Contains(x.Id)));
      Need(rows.Count(x=>x.Id==Info)==1&&rows.Count(x=>x.Id==Tracks)==1&&rows.Any(x=>x.Id==Cluster));
      foreach(uint unique in new[]{Tags,Cues,Chapters,Attachments})Need(rows.Count(x=>x.Id==unique)<=1);
      var labels=rows.ToDictionary(x=>x.At-seg.Data,x=>x.Id);
      var outp=new MatroskaProof{Header=digest?Hash(top[0].At,top[0].End):null};
      Node tags=null;
      foreach(var n in rows){
        if(n.Id==Tags){tags=n;outp.HasTags=true;}
        else if(n.Id==Info){
          foreach(var x in Scoped(n)){
            Need(!SegmentsUnknown.Contains(x.Id));
            if(x.Id==Title){Need(outp.Title==null);outp.Title=Text(x,1024,true);}
            else {Need(x.End-x.Data<=1048576);if(digest)outp.Info.Add(Key(x.Id,Hash(x.At,x.End)));}
          }
        }else if(Protected.Contains(n.Id)){
          if(n.Id==Tracks&&ext==".mka"){
            var entries=Scoped(n).Where(x=>x.Id==0xAE).ToArray();
            Need(entries.Length>0,"UNSUPPORTED_FORMAT");
            foreach(var track in entries){
              var type=Scoped(track).Where(x=>x.Id==0x83).ToArray();
              Need(type.Length==1&&Int(Bytes(type[0],4))==2,"UNSUPPORTED_FORMAT");
            }
          }
          Need(n.End-n.Data<=(n.Id==Cluster?134217728:33554432));
          if(digest)outp.Preserved.Add(Key(n.Id,(n.Id==Cluster?(n.At-seg.Data).ToString()+"/":"")+Hash(n.At,n.End)));
        }else if(n.Id==SeekHead){
          foreach(var seek in Scoped(n)){
            Need(seek.Id==Seek);var p=Scoped(seek);
            Need(p.Count==2&&p.Count(x=>x.Id==SeekId)==1&&p.Count(x=>x.Id==SeekPosition)==1);
            ulong key=Int(Bytes(p.First(x=>x.Id==SeekPosition),8));uint ident;
            Need(key<=Int64.MaxValue&&labels.TryGetValue((long)key,out ident)&&ident==Int(Bytes(p.First(x=>x.Id==SeekId),4)));
          }
        }
      }
      var fields=TagCore.Fields.ToDictionary(x=>x,x=>new List<string>());
      MeasureTags(tags,outp,edited,fields);
      Need(fields["TITLE"].Count<=1);
      if(!String.IsNullOrEmpty(outp.Title)){
        Need(ApprovedText(outp.Title)&&(fields["TITLE"].Count==0||fields["TITLE"][0]==outp.Title));
        if(fields["TITLE"].Count==0)fields["TITLE"].Add(outp.Title);
      }
      outp.Values=fields.ToDictionary(k=>k.Key,v=>v.Value.ToArray());
      return outp;
    }
  }
  internal static MatroskaProof Measure(string p,HashSet<string> edited,bool digest){
    using(var doc=new Doc(p))return doc.Measure(p,edited,digest);
  }
  internal static bool Equivalent(MatroskaProof before,MatroskaProof after){
    return before.Header==after.Header&&before.Preserved.SequenceEqual(after.Preserved)&&
      before.Info.SequenceEqual(after.Info)&&before.Tags.SequenceEqual(after.Tags);
  }
}

