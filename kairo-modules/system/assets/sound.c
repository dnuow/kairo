typedef unsigned short W;
typedef unsigned long D;
typedef void *H;
__declspec(dllimport) W *GetCommandLineW(void);
__declspec(dllimport) W **CommandLineToArgvW(const W *,int *);
__declspec(dllimport) H CreateFileW(const W *,D,D,void *,D,D,H);
__declspec(dllimport) int ReadFile(H,void *,D,D *,void *);
__declspec(dllimport) int CloseHandle(H);
__declspec(dllimport) int PlaySoundW(const W *,H,D);
__declspec(dllimport) void ExitProcess(D);
static unsigned char wav[65536];
static int match(const unsigned char *a,const char *b,int n){for(int i=0;i<n;i++)if(a[i]!=(unsigned char)b[i])return 0;return 1;}
void entry(void){
 int argc=0;W **argv=CommandLineToArgvW(GetCommandLineW(),&argc);if(!argv||argc!=3)ExitProcess(2);
 int gain=0;for(W *p=argv[2];*p;p++){if(*p<'0'||*p>'9'||gain>100)ExitProcess(2);gain=gain*10+*p-'0';}if(gain>100)ExitProcess(2);if(!gain)ExitProcess(0);
 H f=CreateFileW(argv[1],0x80000000UL,1,0,3,0x80,0);if(f==(H)(-1))ExitProcess(3);
 D n=0;int ok=ReadFile(f,wav,sizeof(wav),&n,0);CloseHandle(f);
 if(!ok||n<44||n==sizeof(wav)||!match(wav,"RIFF",4)||!match(wav+8,"WAVEfmt ",8)||!match(wav+36,"data",4)||wav[20]!=1||wav[21]!=0||wav[34]!=16||wav[35]!=0)ExitProcess(4);
 D size=(D)wav[40]|((D)wav[41]<<8)|((D)wav[42]<<16)|((D)wav[43]<<24);if(size!=n-44||size%2)ExitProcess(4);
 for(D i=44;i+1<n;i+=2){int v=(short)((unsigned)wav[i]|((unsigned)wav[i+1]<<8));v=v*gain/100;wav[i]=(unsigned char)v;wav[i+1]=(unsigned char)(v>>8);}
 ExitProcess(PlaySoundW((const W *)wav,0,0x0004|0x0002)?0:5);
}
