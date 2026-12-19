// Independent inventory of unedited container data. Fail closed on ambiguous metadata.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Diagnostics;
using System.Threading;
using System.Web.Script.Serialization;

internal static partial class TagPreservation {
  static int BE16(byte[] b,int at){return b[at]*256+b[at+1];}
  static uint BE32(byte[] b,int at){return ((uint)b[at]<<24)|((uint)b[at+1]<<16)|((uint)b[at+2]<<8)|b[at+3];}
  static uint LE32(byte[] b,int at){return (uint)b[at]|((uint)b[at+1]<<8)|((uint)b[at+2]<<16)|((uint)b[at+3]<<24);}
  static int Sync(byte[] b,int i){if((b[i]|b[i+1]|b[i+2]|b[i+3])>=128)Fail();return (b[i]<<21)|(b[i+1]<<14)|(b[i+2]<<7)|b[i+3];}
  static string Name(byte[] h,int i,int n){return Encoding.GetEncoding(28591).GetString(h,i,n);}
  static byte[] Read(Stream f,int n){
    if(n<0||n>33554432||f.Position>f.Length-n)Fail();
    var b=new byte[n];int got=0;while(got<n){int next=f.Read(b,got,n-got);if(next==0)Fail();got+=next;}
    return b;
  }
  static string Hash(byte[] b){using(var h=SHA256.Create())return Convert.ToBase64String(h.ComputeHash(b));}
  static void Fail(){throw new TagProblem("PRESERVATION_UNVERIFIED");}
  static string Range(Stream f,long n){
    if(n<0||n>f.Length-f.Position)Fail();
    using(var h=SHA256.Create()){
      var b=new byte[65536];
      while(n>0){int k=f.Read(b,0,(int)Math.Min(n,b.Length));if(k==0)Fail();h.TransformBlock(b,0,k,b,0);n-=k;}
      h.TransformFinalBlock(new byte[0],0,0);return Convert.ToBase64String(h.Hash);
    }
  }
  static bool Changed(HashSet<string> changed,string key) {
    return changed.Any(k=>TagCore.Aliases[k].Contains(key.ToUpperInvariant()));
  }
  static IEnumerable<string> Comment(byte[] data,int pos,HashSet<string> changed,bool tailFlag) {
    if(data.Length-pos<4)Fail();
    int vendor=(int)LE32(data,pos);pos+=4;
    if(vendor<0||data.Length-pos-vendor<4)Fail();
    var digests=new List<string>();
    var vendorBytes=new byte[vendor];Buffer.BlockCopy(data,pos,vendorBytes,0,vendor);
    // Library vendor identification is not a user tag. Its raw bytes are kept for native FLAC.
    if(!tailFlag)digests.Add("vendor:"+Hash(vendorBytes));
    pos+=vendor;int count=(int)LE32(data,pos);pos+=4;
    if(count<0||count>4096)Fail();
    for(var i=0;i<count;i++){
      if(data.Length-pos<4)Fail();
      int len=(int)LE32(data,pos);pos+=4;if(len<0||data.Length-pos<len)Fail();
      var raw=TagCore.Utf8.GetString(data,pos,len);pos+=len;
      var ix=raw.IndexOf('=');
      if(ix<=0)Fail();
      var key=raw.Substring(0,ix).ToUpperInvariant();
      if(!Changed(changed,key))digests.Add(key+"="+raw.Substring(ix+1));
    }
    if(tailFlag){ if(pos<data.Length && data[pos]==1)pos++; }
    if(pos!=data.Length)Fail();
    digests.Sort(StringComparer.Ordinal);return digests;
  }
  static void Id3(Stream f,long end,List<string> result,HashSet<string> changed,string nest){
    var header=Read(f,10);
    int version=header[3];
    if(Name(header,0,3)!="ID3"||(version!=3&&version!=4)||header[5]!=0)Fail();
    long framesEnd=f.Position+Sync(header,6);
    if(framesEnd>end || framesEnd-f.Position>33554432)Fail();
    var raw=new List<string>();
    while(f.Position<framesEnd) {
      if(framesEnd-f.Position<10){if(Read(f,(int)(framesEnd-f.Position)).Any(b=>b!=0))Fail();break;}
      var h=Read(f,10);
      if(h[0]==0){if(h.Any(b=>b!=0)||Read(f,(int)(framesEnd-f.Position)).Any(b=>b!=0))Fail();break;}
      string name=Name(h,0,4);
      if(!name.All(c=>c>='0'&&c<='9'||c>='A'&&c<='Z'))Fail();
      long size=version==4?Sync(h,4):(long)BE32(h,4);
      if(size<1||size>framesEnd-f.Position)Fail();
      bool touched=changed.Any(k=>TagCore.CodeFor(k)==name||(k=="DATE"&&(name=="TYER"||name=="TDAT")));
      if(touched)f.Position+=size;
      else raw.Add(name+":"+h[8]+":"+h[9]+":"+Range(f,size));
    }
    raw.Sort(StringComparer.Ordinal);
    foreach(var item in raw)result.Add(nest+item);
  }

  sealed class RawFrame {
    internal string Id; internal byte[] Lead,Body;
  }
  static List<RawFrame> ReadFrames(Stream f, out byte[] header) {
    var probe=Read(f,3);f.Position=0;header=null;
    var list=new List<RawFrame>();
    if(Name(probe,0,3)!="ID3")return list;
    header=Read(f,10);int version=header[3];
    if((version!=3&&version!=4)||header[5]!=0)Fail();
    long end=f.Position+Sync(header,6);
    if(end>f.Length||end>33554432)Fail();
    while(f.Position<end){
      int size=(int)Math.Min(end-f.Position,10);
      var lead=Read(f,size);
      if(lead[0]==0){if(lead.Any(b=>b!=0)||Read(f,(int)(end-f.Position)).Any(b=>b!=0))Fail();break;}
      if(size!=10)Fail();
      int bytes=version==4?Sync(lead,4):(int)BE32(lead,4);
      string id=Name(lead,0,4);
      if(bytes<1||bytes>end-f.Position||!id.All(c=>c>='0'&&c<='9'||c>='A'&&c<='Z'))Fail();
      list.Add(new RawFrame{Id=id,Lead=lead,Body=Read(f,bytes)});
    }
    return list;
  }
  static string FrameField(string id,HashSet<string> changed) {
    return changed.FirstOrDefault(k=>TagCore.CodeFor(k)==id||(k=="DATE"&&(id=="TYER"||id=="TDAT")));
  }
  internal static void GraftMp3Frames(string original,string prepared,HashSet<string> changed) {
    // Let TagLibSharp author the requested ID3 frames, but never let it reserialize
    // unrelated original frames or add/drop a legacy trailing tag or media bytes.
    if(TagCore.Detect(original)!="mp3")return;
    byte[] oldHeader,newHeader;
    List<RawFrame> requested;
    using(var stage=new FileStream(prepared,FileMode.Open,FileAccess.Read,FileShare.Read)){
      var frames=ReadFrames(stage,out newHeader);
      requested=frames.Where(frame=>FrameField(frame.Id,changed)!=null).ToList();
    }
    using(var f=new FileStream(original,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      var before=ReadFrames(f,out oldHeader);
      if(newHeader==null||(oldHeader!=null&&oldHeader[3]!=newHeader[3]))Fail();
      var emitted=new HashSet<string>(StringComparer.Ordinal);
      var frames=new List<RawFrame>();
      foreach(var frame in before){
        string key=FrameField(frame.Id,changed);
        if(key==null)frames.Add(frame);
        else if(emitted.Add(key))frames.AddRange(requested.Where(item=>FrameField(item.Id,changed)==key));
      }
      foreach(var key in changed.OrderBy(k=>k,StringComparer.Ordinal))if(emitted.Add(key))
        frames.AddRange(requested.Where(item=>FrameField(item.Id,changed)==key));
      int size=frames.Sum(frame=>frame.Lead.Length+frame.Body.Length);
      if(size>=33554432)Fail();
      var header=oldHeader??newHeader;
      for(var i=0;i<4;i++)header[9-i]=(byte)((size>>(7*i))&127);
      using(var outFile=new FileStream(prepared,FileMode.Truncate,FileAccess.Write,FileShare.None)){
        outFile.Write(header,0,header.Length);
        foreach(var frame in frames){
          outFile.Write(frame.Lead,0,frame.Lead.Length);
          outFile.Write(frame.Body,0,frame.Body.Length);
        }
        f.CopyTo(outFile);outFile.Flush(true);
      }
    }
  }
  static void Mp3(Stream f,List<string> result,HashSet<string> changed){
    var h=Read(f,4);f.Position=0;
    if(Name(h,0,3)=="ID3")Id3(f,f.Length,result,changed,"mpeg-id3:");
    if(f.Length-f.Position<4)Fail();
    var next=Read(f,2);f.Position-=2;
    if(next[0]!=255||(next[1]&224)!=224)Fail();
    result.Add("mpeg-media-and-legacy-tail:"+Range(f,f.Length-f.Position));
  }
  static void Chunked(Stream f,List<string> result,HashSet<string> changed,bool riff){
    var first=Read(f,12);
    string id=Name(first,0,4),mime=Name(first,8,4);
    long expected=(riff?LE32(first,4):BE32(first,4))+8L;
    if(expected!=f.Length||riff&&(id!="RIFF"||mime!="WAVE")||!riff&&(id!="FORM"||(mime!="AIFF"&&mime!="AIFC")))Fail();
    result.Add(mime);
    int counter=0,id3=0;
    while(f.Position<expected){
      if(++counter>4096)Fail();
      var head=Read(f,8);long size=riff?LE32(head,4):BE32(head,4),end=f.Position+size;
      string key=Name(head,0,4);
      if(end>expected||end<0)Fail();
      if(String.Equals(key,"id3 ",StringComparison.OrdinalIgnoreCase)){
        if(++id3>1)Fail();
        Id3(f,end,result,changed,"chunk-id3:");
        if(f.Position!=end)Fail();
      }else if(riff&&key=="LIST"&&size>=4){
        var at=f.Position;
        if(Name(Read(f,4),0,4)=="INFO"){
          f.Position=at;
          var payload=Read(f,(int)size);
          foreach(var part in InfoLayout(payload)){
            string field;
            if(RiffFields.TryGetValue(part.Key,out field)&&changed.Contains(field))continue;
            var raw=new byte[part.Total];Buffer.BlockCopy(payload,(int)part.Offset,raw,0,raw.Length);
            result.Add("riff-info:"+part.Key+":"+Hash(raw));
          }
        }else{f.Position=at;result.Add("chunk:"+key+":"+Range(f,size));}
      }else{
        string field;
        if(!riff&&AiffFields.TryGetValue(key,out field)&&changed.Contains(field))f.Position=end;
        else result.Add("chunk:"+key+":"+Range(f,size));
      }
      if((size&1)!=0){
        var b=Read(f,1)[0];
        string field;
        if(!String.Equals(key,"id3 ",StringComparison.OrdinalIgnoreCase)&&!(riff&&key=="LIST")&&
           !( !riff&&AiffFields.TryGetValue(key,out field)&&changed.Contains(field)))result.Add("pad:"+b);
      }
    }
  }

  sealed class MetaHandler { internal long Offset; internal byte[] Data; }
  static MetaHandler LocateHandler(Stream f,long end,int depth) {
    string[] chain={"moov","udta","meta","hdlr"};
    MetaHandler found=null;
    while(f.Position<end){
      if(end-f.Position<8)Fail();
      var head=Read(f,8);long size=BE32(head,0);long header=8;
      if(size==1){var small=Read(f,8);if(BE32(small,0)!=0)Fail();size=BE32(small,4);header=16;}
      else if(size==0)size=end-f.Position+header;
      if(size<header||size-header>end-f.Position)Fail();
      long body=size-header,stop=f.Position+body;
      if(Name(head,4,4)==chain[depth]){
        MetaHandler node;
        if(depth==3) {
          if(body<24||body>4096)Fail();
          long offset=f.Position;var data=Read(f,(int)body);
          if(Name(data,8,4)!="mdir")Fail();
          node=new MetaHandler{Offset=offset,Data=data};
        }else {
          if(depth==2){if(body<4||Read(f,4).Any(x=>x!=0))Fail();}
          node=LocateHandler(f,stop,depth+1);
        }
        if(node!=null){if(found!=null)Fail();found=node;}
      }
      f.Position=stop;
    }
    return found;
  }
  internal static void GraftMp4Handler(string original,string prepared){
    if(TagCore.Detect(original)!="mp4")return;
    MetaHandler before;
    using(var f=new FileStream(original,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete))
      before=LocateHandler(f,f.Length,0);
    using(var stage=new FileStream(prepared,FileMode.Open,FileAccess.ReadWrite,FileShare.None)){
      var after=LocateHandler(stage,stage.Length,0);
      if(before==null||after==null||before.Data.Length>after.Data.Length)Fail();
      // Keep every original handler byte; only the TagLib-created extra space may follow as zero padding.
      var restored=new byte[after.Data.Length];Buffer.BlockCopy(before.Data,0,restored,0,before.Data.Length);
      stage.Position=after.Offset;stage.Write(restored,0,restored.Length);stage.Flush(true);
    }
  }
  static readonly HashSet<string> Mp4Trees=new HashSet<string>{"moov","udta","meta","trak","mdia","minf","stbl","edts","dinf","moof","traf","mfra","ilst"};
  static void Boxes(Stream f,long end,string location,int depth,List<string> result,HashSet<string> changed,ref int count){
    if(depth>20)Fail();
    while(f.Position<end) {
      if(end-f.Position<8||++count>40000)Fail();
      var h=Read(f,8);long len=BE32(h,0);string kind=Name(h,4,4);
      int hdr=8;
      if(len==1){
        var ext=Read(f,8);if(BE32(ext,0)>0)Fail();len=BE32(ext,4);hdr=16;
      }else if(len==0) len=end-f.Position+8;
      if(len<hdr||len-hdr>end-f.Position)Fail();
      long body=len-hdr, boxEnd=f.Position+body;
      bool insideIlst=location.EndsWith("/ilst",StringComparison.Ordinal);
      var here=location+"/"+kind;
      if(insideIlst) {
        bool targeted=changed.Any(k=>TagCore.AppleCodeFor(k)==kind||(k=="GENRE"&&kind=="gnre"));
        if(targeted)f.Position=boxEnd;
        else result.Add(here+":"+Range(f,body));
      } else if(kind=="free"||kind=="skip"||kind=="wide"){
        f.Position=boxEnd;
      } else if((kind=="stco"||kind=="co64")&&location.EndsWith("/stbl",StringComparison.Ordinal)) {
        // Relative offsets can move with tags. Independent packet inventory verifies the offsets still map to every intended packet.
        var data=Read(f,8);long entries=BE32(data,4);
        if(data[0]!=0||data[1]!=0||data[2]!=0||data[3]!=0||entries*(kind=="co64"?8:4)!=body-8)Fail();
        result.Add(location+"/sample-offsets:"+entries);f.Position=boxEnd;
      } else if(Mp4Trees.Contains(kind)) {
        if(kind=="meta"){if(body<4)Fail();if(Read(f,4).Any(x=>x!=0))Fail();}
        // TagLib may add a new empty metadata wrapper; children, not wrapper size, are authoritative.
        Boxes(f,boxEnd,here,depth+1,result,changed,ref count);
      }else if(here=="/moov/udta/meta/hdlr") {
        if(body<24||body>4096)Fail();
        var original=Read(f,(int)body);
        if(Name(original,8,4)!="mdir")Fail();
        int n=original.Length;while(n>24&&original[n-1]==0)--n;
        if(n!=original.Length)Array.Resize(ref original,n);
        result.Add(here+":"+Hash(original));
      }else result.Add(here+":"+Range(f,body));
      if(f.Position!=boxEnd)Fail();
    }
  }
  sealed class OggStream {
    internal int Index=0;
    internal bool Eos=false;
    internal string Codec="";
    internal MemoryStream Packet=new MemoryStream();
    internal uint NextPage=0;
  }
  static void Ogg(Stream f,List<string> result,HashSet<string> changed) {
    var streams=new Dictionary<uint,OggStream>();
    while(f.Position<f.Length){
      var head=Read(f,27);
      if(Name(head,0,4)!="OggS"||head[4]!=0||(head[5]&248)!=0)Fail();
      uint serial=LE32(head,14), page=LE32(head,18);OggStream stream;
      if(!streams.TryGetValue(serial,out stream)){
        if(page!=0||(head[5]&2)==0||streams.Count>=8)Fail();
        stream=new OggStream();streams.Add(serial,stream);
      }
      if(stream.Eos||page!=stream.NextPage++||(((head[5]&1)!=0)!=(stream.Packet.Length>0)))Fail();
      foreach(var size in Read(f,head[26])) {
        if(stream.Packet.Length>16777216)Fail();
        var part=Read(f,size);stream.Packet.Write(part,0,size);
        if(size==255)continue;
        var packet=stream.Packet.ToArray();stream.Packet.SetLength(0);
        int i=stream.Index++;
        if(i==0){
          if(packet.Length>=7&&packet[0]==1&&Name(packet,1,6)=="vorbis")stream.Codec="vorbis";
          else if(packet.Length>=8&&Name(packet,0,8)=="OpusHead")stream.Codec="opus";
          else if(packet.Length>=7&&packet[0]==128&&Name(packet,1,6)=="theora")stream.Codec="theora";
        }
        int comment=0;
        if(i==1&&packet.Length>=8){
          if(stream.Codec=="vorbis"&&packet[0]==3&&Name(packet,1,6)=="vorbis")comment=7;
          if(stream.Codec=="opus"&&Name(packet,0,8)=="OpusTags")comment=8;
          if(stream.Codec=="theora"&&packet[0]==129&&Name(packet,1,6)=="theora")comment=7;
        }
        if(comment>0)result.AddRange(Comment(packet,comment,changed,true).Select(s=>serial.ToString()+":xiph:"+s));
        else result.Add(serial+":"+i+":"+Hash(packet));
      }
      if((head[5]&4)!=0){if(stream.Packet.Length!=0)Fail();stream.Eos=true;}
      if(result.Count>200000)Fail();
    }
    if(streams.Count==0||streams.Values.Any(s=>!s.Eos)||!streams.Values.Any(s=>s.Codec=="vorbis"||s.Codec=="opus"||s.Codec=="theora"))Fail();
  }

  sealed class HeaderPage {
    internal long Offset,End;
    internal uint Serial;
    internal int Index,Last,Start,Stop;
    internal byte[] Head,Laces,Body;
    internal byte[] Comment {get{
      var p=new byte[Stop-Start];Buffer.BlockCopy(Body,Start,p,0,p.Length);return p;
    }}
  }
  static HeaderPage FindVorbisHeader(Stream f,bool verifySingleSerial){
    int packet=0;uint serial=0;
    for(int page=0;page<16;page++){
      long offset=f.Position;
      var h=Read(f,27);
      if(Name(h,0,4)!="OggS"||h[4]!=0||(h[5]&1)!=0)Fail();
      if(page==0){
        if((h[5]&2)==0||LE32(h,18)!=0)Fail();
        serial=LE32(h,14);
      }
      if(LE32(h,14)!=serial)Fail();
      var lace=Read(f,h[26]);var body=Read(f,lace.Sum(x=>(int)x));
      int first=0,from=0,pos=0;
      for(int i=0;i<lace.Length;i++){
        pos+=lace[i];
        if(lace[i]==255)continue;
        if(packet==0&&(pos-from<7||body[from]!=1||Name(body,from+1,6)!="vorbis"))return null;
        if(packet==1){
          if(pos-from<8||body[from]!=3||Name(body,from+1,6)!="vorbis")Fail();
          var found=new HeaderPage{Offset=offset,End=f.Position,Serial=serial,Index=first,Last=i,
            Start=from,Stop=pos,Head=h,Laces=lace,Body=body};
          if(verifySingleSerial){
            while(f.Position<f.Length){
              var p=Read(f,27);
              if(Name(p,0,4)!="OggS"||p[4]!=0||LE32(p,14)!=serial)Fail();
              int next=Read(f,p[26]).Sum(x=>(int)x);
              if(next>f.Length-f.Position)Fail();
              f.Position+=next;
            }
          }
          return found;
        }
        packet++;first=i+1;from=pos;
      }
      if(first!=lace.Length)Fail();
    }
    Fail();return null;
  }
  static uint OggChecksum(byte[] page){
    uint crc=0;
    foreach(byte b in page){
      crc^=(uint)b<<24;
      for(int bit=0;bit<8;bit++)crc=((crc&0x80000000u)!=0)?(crc<<1)^0x04c11db7u:crc<<1;
    }
    return crc;
  }
  static void CopyBytes(Stream input,Stream output,long left){
    var chunk=new byte[65536];
    while(left>0){int k=input.Read(chunk,0,(int)Math.Min(left,chunk.Length));if(k==0)Fail();output.Write(chunk,0,k);left-=k;}
  }
  internal static void GraftVorbisPage(string original,string prepared){
    if(TagCore.Detect(original)!="ogg")return;
    HeaderPage input;
    using(var orig=new FileStream(original,FileMode.Open,FileAccess.Read,FileShare.Read|FileShare.Delete)){
      input=FindVorbisHeader(orig,true);
      if(input==null)return; // Opus and Theora are already verified via their own packet inventory.
      HeaderPage candidate;
      using(var stage=new FileStream(prepared,FileMode.Open,FileAccess.Read,FileShare.Read))
         candidate=FindVorbisHeader(stage,false);
      if(candidate==null)Fail();
      byte[] newComment=candidate.Comment;
      // Preserve source packet/page boundaries and source time granules. Only the single
      // Vorbis comment in a self-contained header page, its lacing and checksum may change.
      int count=input.Index+(newComment.Length/255)+1+(input.Laces.Length-input.Last-1);
      if(count>255)Fail();
      var laces=new List<byte>();laces.AddRange(input.Laces.Take(input.Index));
      for(int left=newComment.Length;left>=255;left-=255)laces.Add(255);
      laces.Add((byte)(newComment.Length%255));laces.AddRange(input.Laces.Skip(input.Last+1));
      var head=input.Head;head[26]=(byte)count;Array.Clear(head,22,4);
      byte[] page;
      using(var memory=new MemoryStream()){
        memory.Write(head,0,head.Length);
        memory.Write(laces.ToArray(),0,laces.Count);
        memory.Write(input.Body,0,input.Start);
        memory.Write(newComment,0,newComment.Length);
        memory.Write(input.Body,input.Stop,input.Body.Length-input.Stop);
        page=memory.ToArray();
      }
      uint crc=OggChecksum(page);
      for(int j=0;j<4;j++)page[22+j]=(byte)(crc>>(8*j));
      orig.Position=0;
      using(var stage=new FileStream(prepared,FileMode.Truncate,FileAccess.Write,FileShare.None)){
        CopyBytes(orig,stage,input.Offset);stage.Write(page,0,page.Length);
        orig.Position=input.End;orig.CopyTo(stage);stage.Flush(true);
      }
    }
  }
  internal static List<string> Inventory(string path,string family,HashSet<string> changed){
    var result=new List<string>();
    using(var f=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.ReadWrite|FileShare.Delete)){
      if(f.Length<16||f.Length>1073741824L)Fail();
      switch(family) {
        case "flac":result.AddRange(ComparableFlac(f,changed));break;
        case "mp3":Mp3(f,result,changed);break;
        case "riff":Chunked(f,result,changed,true);break;
        case "aiff":Chunked(f,result,changed,false);break;
        case "ogg":Ogg(f,result,changed);break;
        case "mp4":int count=0;Boxes(f,f.Length,"",0,result,changed,ref count);break;
        default:throw new TagProblem("UNSUPPORTED_FORMAT");
      }
    }
    return result;
  }
  internal static string Packets(string ffprobe,string path,bool omitOggCommentMetadata=false) {
    return WindowsNativePacket.Read(ffprobe,path,omitOggCommentMetadata,WorkerBudget.ProbeMillis());
  }
  internal static void Verify(string original,string prepared,string family,HashSet<string> changed,string ffprobe){
    if(family!="matroska"&&!Inventory(original,family,changed).SequenceEqual(Inventory(prepared,family,changed)))Fail();
    if(Packets(ffprobe,original,family=="ogg")!=Packets(ffprobe,prepared,family=="ogg"))Fail();
  }
}

