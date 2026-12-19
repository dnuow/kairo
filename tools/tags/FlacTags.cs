// Bounded FLAC metadata graft. The original handle is read-only and no frames are re-encoded.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

internal static partial class TagPreservation {
  sealed class FlacMetaBlock {
    internal int Type, Size; internal long Position;
  }
  static List<FlacMetaBlock> FlacLayout(Stream f) {
    if(Name(Read(f,4),0,4)!="fLaC")Fail();
    bool comment=false;
    var blocks=new List<FlacMetaBlock>();
    for(int i=0;i<128;i++){
      var h=Read(f,4);int type=h[0]&127, n=h[1]*65536+h[2]*256+h[3];
      if(type==127||(i==0&&(type!=0||n!=34))||(i>0&&type==0)||f.Position+n>33554432||f.Position>f.Length-n)Fail();
      if(type==4 && (comment||n>1048576))Fail();
      if(type==4)comment=true;
      blocks.Add(new FlacMetaBlock{Type=type,Size=n,Position=f.Position});
      f.Position+=n;
      if((h[0]&128)!=0){
        if(f.Length-f.Position<2)Fail();
        return blocks;
      }
    }
    Fail();return blocks;
  }
  sealed class FlacCommentField {
    internal string Key, Value; internal byte[] Exact;
  }
  static byte[] FlacCommentVendor=Encoding.ASCII.GetBytes("KAIRO");
  static List<FlacCommentField> ReadFlacFields(byte[] data,out byte[] vendor) {
    using(var f=new MemoryStream(data,false)){
      uint vendorLen=LE32(Read(f,4),0);
      if(vendorLen>1048576)Fail();
      vendor=Read(f,(int)vendorLen);
      TagCore.Utf8.GetString(vendor);
      uint count=LE32(Read(f,4),0);
      if(count>4096)Fail();
      var list=new List<FlacCommentField>();
      for(uint k=0;k<count;k++){
        uint n=LE32(Read(f,4),0);
        if(n>1048576)Fail();
        var raw=Read(f,(int)n);
        var s=TagCore.Utf8.GetString(raw);
        int equals=s.IndexOf('=');
        if(equals<=0)Fail();
        string key=s.Substring(0,equals);
        if(!key.All(c=>c>=32&&c<=125&&c!='='))Fail();
        list.Add(new FlacCommentField{Key=key,Value=s.Substring(equals+1),Exact=raw});
      }
      if(f.Position!=f.Length)Fail();
      return list;
    }
  }
  static List<FlacCommentField> GetFlacFields(Stream f,List<FlacMetaBlock> layout,out byte[] vendor) {
    var comment=layout.SingleOrDefault(block=>block.Type==4);
    if(comment==null){vendor=null;return new List<FlacCommentField>();}
    f.Position=comment.Position;
    return ReadFlacFields(Read(f,comment.Size),out vendor);
  }
  internal static TagSnapshot SnapshotFlac(string path) {
    using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)){
      byte[] vendor;
      var raw=GetFlacFields(f,FlacLayout(f),out vendor);
      var values=new Dictionary<string,string[]>(StringComparer.Ordinal);
      foreach(var key in TagCore.Fields){
        var aliases=TagCore.Aliases[key];
        string total=null;
        if(key=="TRACKNUMBER"||key=="DISCNUMBER"){
          var totalField=raw.FirstOrDefault(field=>aliases.Skip(2).Contains(field.Key,StringComparer.OrdinalIgnoreCase));
          if(totalField!=null && totalField.Value.Length<=4 && totalField.Value.All(c=>c>='0'&&c<='9'))total=totalField.Value;
        }
        var entries=TagCore.Empty;
        foreach(var alias in aliases.Where((name,index)=>total==null||index<2)){
          if((key=="TRACKNUMBER"||key=="DISCNUMBER") && Array.IndexOf(aliases,alias)>1)break;
          var match=raw.Where(field=>String.Equals(alias,field.Key,StringComparison.OrdinalIgnoreCase)).Select(field=>field.Value).ToArray();
          if(match.Length==0)continue;
          if(match.Length==1&&total!=null&&match[0].IndexOf('/')<0)match[0]+="/"+total;
          entries=match;break;
        }
        if(entries.Length>32||entries.Any(s=>TagCore.Utf8.GetByteCount(s)>1024||s.Any(Char.IsControl)))Fail();
        values[key]=entries;
      }
      return new TagSnapshot {format="flac",values=values};
    }
  }
  static void FlacLength(Stream f,int n){
    for(int i=0;i<4;i++)f.WriteByte((byte)(n>>(8*i)));
  }
  static byte[] RenderFlacFields(byte[] vendor,List<byte[]> fields) {
    long total=8+vendor.Length+fields.Sum(field=>4L+field.Length);
    if(total>1048576||fields.Count>4096)Fail();
    using(var f=new MemoryStream((int)total)){
      FlacLength(f,vendor.Length);f.Write(vendor,0,vendor.Length);
      FlacLength(f,fields.Count);
      foreach(var field in fields){FlacLength(f,field.Length);f.Write(field,0,field.Length);}
      return f.ToArray();
    }
  }
  internal static void GraftFlac(string original,string prepared,IList<TagEdit> edits,HashSet<string> changed) {
    if(TagCore.Detect(original)!="flac")return;
    using(var src=new FileStream(original,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      var layout=FlacLayout(src);long audioStart=src.Position;
      byte[] oldVendor;
      var fields=GetFlacFields(src,layout,out oldVendor);
      var replacement=fields.Where(f=>!Changed(changed,f.Key)).Select(f=>f.Exact).ToList();
      foreach(var edit in edits)if(!edit.clear)replacement.Add(TagCore.Utf8.GetBytes(edit.key+"="+edit.value));
      if(oldVendor==null&&replacement.Count==0)return;
      var comment=RenderFlacFields(oldVendor??FlacCommentVendor,replacement);
      if(oldVendor==null){
        if(layout.Count>=128)Fail();
        layout.Add(new FlacMetaBlock{Type=4,Size=comment.Length,Position=-1});
      }
      using(var dst=new FileStream(prepared,FileMode.Truncate,FileAccess.Write,FileShare.None)){
        var signature=Encoding.ASCII.GetBytes("fLaC");dst.Write(signature,0,signature.Length);
        for(int i=0;i<layout.Count;i++){
          var item=layout[i];int n=item.Type==4?comment.Length:item.Size;
          dst.WriteByte((byte)(item.Type|(i==layout.Count-1?128:0)));
          dst.WriteByte((byte)(n>>16));dst.WriteByte((byte)(n>>8));dst.WriteByte((byte)n);
          if(item.Type==4){dst.Write(comment,0,comment.Length);}
          else{src.Position=item.Position;CopyBytes(src,dst,n);}
        }
        src.Position=audioStart;CopyBytes(src,dst,src.Length-audioStart);dst.Flush(true);
      }
    }
  }
  static List<string> ComparableFlac(Stream f,HashSet<string> changed) {
    var layout=FlacLayout(f);long audioStart=f.Position;
    var result=new List<string>();
    byte[] vendor;var fields=GetFlacFields(f,layout,out vendor);
    result.Add("flac-vc:vendor:"+Hash(vendor??FlacCommentVendor));
    foreach(var field in fields)if(!Changed(changed,field.Key))result.Add("flac-vc:exact:"+Hash(field.Exact));
    foreach(var item in layout){
      if(item.Type==4)continue;
      f.Position=item.Position;result.Add("flac-block:"+item.Type+":"+Range(f,item.Size));
    }
    f.Position=audioStart;result.Add("flac-media:"+Range(f,f.Length-f.Position));
    return result;
  }
}

