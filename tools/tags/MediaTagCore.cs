// KAIRO staged tag editing. No original-file write API is present in this component.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Web.Script.Serialization;
using TL=TagLib;

internal sealed class TagProblem : Exception {
  internal readonly string Status;
  internal TagProblem(string status) : base(status) { Status=status; }
}
internal sealed class TagEdit {
  public string key { get; set; }
  public string value { get; set; }
  public bool clear { get; set; }
}
internal sealed class TagSnapshot {
  public string format { get; set; }
  public Dictionary<string,string[]> values { get; set; }
}
internal static class TagCore {
  internal static readonly string[] Fields={"TITLE","ARTIST","ALBUM","ALBUMARTIST","TRACKNUMBER","DISCNUMBER","DATE","GENRE"};
  internal static readonly Dictionary<string,string> Extensions=new Dictionary<string,string>(StringComparer.OrdinalIgnoreCase) {
    {".mkv","matroska"},{".mka","matroska"},{".webm","matroska"},{".flac","flac"},{".mp3","mp3"},{".wav","riff"},{".wave","riff"},{".aif","aiff"},{".aiff","aiff"},
    {".m4a","mp4"},{".mp4","mp4"},{".m4v","mp4"},{".mov","mp4"},{".m4b","mp4"},
    {".ogg","ogg"},{".oga","ogg"},{".opus","ogg"},{".spx","ogg"},{".ogv","ogg"}
  };
  private static readonly Dictionary<string,string> Frames=new Dictionary<string,string> {
    {"TITLE","TIT2"},{"ARTIST","TPE1"},{"ALBUM","TALB"},{"ALBUMARTIST","TPE2"},{"TRACKNUMBER","TRCK"},
    {"DISCNUMBER","TPOS"},{"DATE","TDRC"},{"GENRE","TCON"}
  };
  private static readonly Dictionary<string,string> Apple=new Dictionary<string,string> {
    {"TITLE","\u00a9nam"},{"ARTIST","\u00a9ART"},{"ALBUM","\u00a9alb"},{"ALBUMARTIST","aART"},
    {"DATE","\u00a9day"},{"GENRE","\u00a9gen"}
  };
  internal static readonly Dictionary<string,string[]> Aliases=new Dictionary<string,string[]> {
    {"TITLE",new[]{"TITLE"}},{"ARTIST",new[]{"ARTIST"}},{"ALBUM",new[]{"ALBUM"}},
    {"ALBUMARTIST",new[]{"ALBUMARTIST","ALBUM_ARTIST","ALBUM ARTIST"}},
    {"TRACKNUMBER",new[]{"TRACKNUMBER","TRACK","TRACKTOTAL","TOTALTRACKS","TRACK_TOTAL"}},
    {"DISCNUMBER",new[]{"DISCNUMBER","DISC","PARTOFSET","DISCTOTAL","TOTALDISCS","DISC_TOTAL"}},
    {"DATE",new[]{"DATE","YEAR"}},{"GENRE",new[]{"GENRE"}}
  };
  internal static readonly Encoding Utf8=new UTF8Encoding(false,true);
  internal static readonly string[] Empty=new string[0];
  internal static string Detect(string path) {
    string format;
    if(!Extensions.TryGetValue(Path.GetExtension(path),out format)) throw new TagProblem("UNSUPPORTED_FORMAT");
    return format;
  }
  static TL.ByteVector Code(string s) { return TL.ByteVector.FromString(s,TL.StringType.Latin1); }
  internal static string CodeFor(string key) { return Frames[key]; }
  internal static string AppleCodeFor(string key) {
    return key=="TRACKNUMBER"?"trkn":key=="DISCNUMBER"?"disk":Apple[key];
  }
  static TL.Tag Tags(TL.File f,string family,bool create) {
    TL.TagTypes type=family=="mp4"?TL.TagTypes.Apple:
      (family=="flac"||family=="ogg")?TL.TagTypes.Xiph:TL.TagTypes.Id3v2;
    var tags=f.GetTag(type,create);
    return tags;
  }
  static string[] Values(TL.Tag tag,string key) {
    if(tag==null)return Empty;
    var x=tag as TL.Ogg.XiphComment;
    if(x!=null) {
      foreach(var alias in Aliases[key]) {
        if(alias.EndsWith("TOTAL",StringComparison.Ordinal) || alias.StartsWith("TOTAL",StringComparison.Ordinal)
            || alias.EndsWith("_TOTAL",StringComparison.Ordinal)) continue;
        var list=x.GetField(alias);
        if(list!=null&&list.Length>0) {
          if((key=="TRACKNUMBER"||key=="DISCNUMBER")&&list.Length==1&&list[0].IndexOf('/')<0) {
            uint total=key=="TRACKNUMBER"?tag.TrackCount:tag.DiscCount;
            if(total>0)return new[]{list[0]+"/"+total};
          }
          return list;
        }
      }
      return Empty;
    }
    var id=tag as TL.Id3v2.Tag;
    if(id!=null) {
      var text=TL.Id3v2.TextInformationFrame.Get(id,Code(Frames[key]),false);
      return text==null?Empty:text.Text;
    }
    var apple=tag as TL.Mpeg4.AppleTag;
    if(apple!=null && Apple.ContainsKey(key)) {
      var array=apple.GetText(Code(Apple[key]));
      if(array!=null&&array.Length>0)return array;
    }
    switch(key) {
      case "TITLE":return One(tag.Title);
      case "ARTIST":return tag.Performers;
      case "ALBUM":return One(tag.Album);
      case "ALBUMARTIST":return tag.AlbumArtists;
      case "TRACKNUMBER":return Counter(tag.Track,tag.TrackCount);
      case "DISCNUMBER":return Counter(tag.Disc,tag.DiscCount);
      case "DATE":return tag.Year==0?Empty:One(tag.Year.ToString("D4",CultureInfo.InvariantCulture));
      case "GENRE":return tag.Genres;
      default:throw new TagProblem("INVALID_REQUEST");
    }
  }
  static string[] One(string v) { return String.IsNullOrEmpty(v)?Empty:new[]{v}; }
  static string[] Counter(uint number,uint total) { return number==0?Empty:One(total==0?number.ToString():number+"/"+total); }

  static TagSnapshot ReadSnapshot(string family,TL.Tag tag,Dictionary<string,List<string>> legacy) {
    var values=new Dictionary<string,string[]>(StringComparer.Ordinal);
    foreach(var key in Fields) {
      var list=Values(tag,key)??Empty;
      List<string> fromPcm;
      if(list.Length==0&&legacy.TryGetValue(key,out fromPcm))list=fromPcm.ToArray();
      if(list.Length>32||list.Any(s=>s==null||Utf8.GetByteCount(s)>1024||s.Any(Char.IsControl))) throw new TagProblem("PRESERVATION_UNVERIFIED");
      values[key]=list;
    }
    return new TagSnapshot {format=family,values=values};
  }
  internal static TagSnapshot Snapshot(string path) {
    string family=Detect(path);
    if(family=="matroska")return MatroskaNativeWriter.Snapshot(path);
    if(family=="flac")return TagPreservation.SnapshotFlac(path);
    var legacy=TagPreservation.ReadPcmLegacy(path,family);
    if(family=="riff"||family=="aiff"){
      // AIFF files with a valid odd-sized metadata chunk can be rejected by
      // TagLibSharp's overall AIFF scanner. Read that exact embedded ID3 payload
      // with TagLibSharp instead, after the independent padded IFF/RIFF parser.
      var bytes=TagPreservation.PcmEmbeddedId3(path,family);
      TL.Tag tag=bytes==null?null:new TL.Id3v2.Tag(new TL.ByteVector(bytes));
      return ReadSnapshot(family,tag,legacy);
    }
    using(var f=TL.File.Create(path,TL.ReadStyle.None)) {
      if(f==null||f.PossiblyCorrupt) throw new TagProblem("UNSUPPORTED_FORMAT");
      return ReadSnapshot(family,Tags(f,family,false),legacy);
    }
  }
  internal static HashSet<string> Validate(IList<TagEdit> edits) {
    if(edits==null||edits.Count<1||edits.Count>Fields.Length)throw new TagProblem("INVALID_REQUEST");
    var keys=new HashSet<string>(StringComparer.Ordinal);
    foreach(var e in edits) {
      if(e==null||!Fields.Contains(e.key)||!keys.Add(e.key))throw new TagProblem("INVALID_REQUEST");
      if(e.clear) {if(e.value!=null)throw new TagProblem("INVALID_REQUEST");continue;}
      string s=e.value;
      if(String.IsNullOrWhiteSpace(s)||Utf8.GetByteCount(s)>1024||s.Any(Char.IsControl))throw new TagProblem("FIELD_VALUE");
      if(e.key=="TRACKNUMBER"||e.key=="DISCNUMBER") {
        var parts=s.Split('/');
        uint i,total;
        if(parts.Length>2||!TryNumber(parts[0],out i)||i==0||
           (parts.Length==2&&(!TryNumber(parts[1],out total)||total<i)))throw new TagProblem("FIELD_VALUE");
      }
      if(e.key=="DATE") {
        bool ok=false;
        if(s.Length==4) {uint y;ok=TryNumber(s,out y)&&y>0;}
        else {
          DateTime date;
          ok=DateTime.TryParseExact(s,new[]{"yyyy-MM","yyyy-MM-dd"},CultureInfo.InvariantCulture,DateTimeStyles.None,out date);
        }
        if(!ok)throw new TagProblem("FIELD_VALUE");
      }
    }
    return keys;
  }
  static bool TryNumber(string s,out uint v) {
    v=0;return s.Length>0&&s.Length<=4&&s.All(c=>c>='0'&&c<='9')&&uint.TryParse(s,NumberStyles.None,CultureInfo.InvariantCulture,out v);
  }
  static void Apply(TL.Tag tag,TagEdit e) {
    var values=e.clear?Empty:new[]{e.value};
    var x=tag as TL.Ogg.XiphComment;
    if(x!=null) {
      foreach(var alias in Aliases[e.key])x.SetField(alias,Empty);
      if(!e.clear)x.SetField(e.key,values);
      return;
    }
    var id=tag as TL.Id3v2.Tag;
    if(id!=null) { id.SetTextFrame(Code(Frames[e.key]),values); return; }
    var a=tag as TL.Mpeg4.AppleTag;
    if(a!=null&&Apple.ContainsKey(e.key)){a.SetText(Code(Apple[e.key]),values);return;}
    uint n=0,total=0;
    if(!e.clear&&(e.key=="TRACKNUMBER"||e.key=="DISCNUMBER")){
      var parts=e.value.Split('/'); TryNumber(parts[0],out n);if(parts.Length==2)TryNumber(parts[1],out total);
    }
    switch(e.key) {
      case "TITLE":tag.Title=e.value;break;
      case "ARTIST":tag.Performers=values;break;
      case "ALBUM":tag.Album=e.value;break;
      case "ALBUMARTIST":tag.AlbumArtists=values;break;
      case "TRACKNUMBER":tag.Track=n;tag.TrackCount=total;break;
      case "DISCNUMBER":tag.Disc=n;tag.DiscCount=total;break;
      case "DATE":
        if(!e.clear&&(e.value.Length!=4||!TryNumber(e.value,out n)))throw new TagProblem("FIELD_VALUE");
        tag.Year=n;break;
      case "GENRE":tag.Genres=values;break;
      default:throw new TagProblem("INVALID_REQUEST");
    }
  }
  internal static byte[] RenderPcmEdits(byte version,IList<TagEdit> edits) {
    var tag=new TL.Id3v2.Tag();
    tag.Version=version;
    foreach(var edit in edits)Apply(tag,edit);
    return tag.Render().Data;
  }
  internal static void EditStage(string stage,IList<TagEdit> edits) {
    Validate(edits);
    var format=Detect(stage);
    if(format=="riff"||format=="aiff"||format=="flac"||format=="matroska")return;
    using(var f=TL.File.Create(stage,TL.ReadStyle.None)) {
      if(f==null||f.PossiblyCorrupt||!f.Writeable)throw new TagProblem("UNSUPPORTED_FORMAT");
      var family=Detect(stage);
      var tag=Tags(f,family,true);
      if(tag==null)throw new TagProblem("UNSUPPORTED_FORMAT");
      foreach(var edit in edits)Apply(tag,edit);
      f.Save();
    }
  }
  internal static void ValidateReadback(TagSnapshot old,TagSnapshot current,IList<TagEdit> edits) {
    if(old.format!=current.format)throw new TagProblem("PRESERVATION_UNVERIFIED");
    var changed=edits.ToDictionary(e=>e.key,StringComparer.Ordinal);
    foreach(var key in Fields) {
      TagEdit e;
      var expected=changed.TryGetValue(key,out e)?(e.clear?Empty:new[]{e.value}):old.values[key];
      if(!expected.SequenceEqual(current.values[key]))throw new TagProblem("PRESERVATION_UNVERIFIED");
    }
  }
}
