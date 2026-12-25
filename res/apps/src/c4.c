/* c4.c - "C in four functions" by Robert Swierczek (github.com/rswier/c4),
 * ported to the OpenTTY RV32IM ELF emulator.
 *
 * Port notes:
 *   - system #include's and "#define int long long" are omitted: on RV32IM int
 *     is already 32 bits and five 256KB pools do not fit in the fixed 1MB RAM;
 *   - poolsz is 60KB (5 x 60KB = 300KB, inside the emulator's heap regions);
 *   - libc functions are resolved by the guest runtime (res/lib/libc.s +
 *     src/ELF.java), including the lcdui_* and opentty_* library calls;
 *   - a small preprocessor handles quoted #include (next to the source or
 *     under /lib/), object-like #define constants, #undef, #ifdef/#ifndef/
 *     #if/#else/#endif before parsing, so programs can use the pkg-installed
 *     /lib/opentty.h and /lib/lcdui.h header fragments.
 *
 * Build: ./build-elf.sh res/apps/src/c4.c -stdlib -o res/apps/dist/c4
 * Usage: c4 [-s] [-d] /tmp/prog.c
 */
int printf(const char *fmt, ...);
int open(const char *path, int flags, int mode);
int read(int fd, void *buf, int count);
int close(int fd);
void *malloc(int size);
void free(void *p);
int memset(void *dst, int c, int n);
int memcmp(const void *a, const void *b, int n);
void exit(int status);
int opentty_setproc(const char *key, ...);
int opentty_call(int id, int *args);

char *p, *lp, // current position in source code
     *data;   // data/bss pointer

int *e, *le,  // current position in emitted code
    *id,      // currently parsed identifier
    *sym,     // symbol table (simple list of identifiers)
    tk,       // current token
    ival,     // current token value
    ty,       // current expression type
    loc,      // local variable offset
    line,     // current line number
    src,      // print source and assembly flag
    debug;    // print executed instructions

// tokens and classes (operators last and in precedence order)
enum {
  Num = 128, Fun, Sys, Lib, Glo, Loc, Id,
  Char, Else, Enum, If, Int, Return, Sizeof, While,
  Assign, Cond, Lor, Lan, Or, Xor, And, Eq, Ne, Lt, Gt, Le, Ge, Shl, Shr, Add, Sub, Mul, Div, Mod, Inc, Dec, Brak
};

// opcodes
enum { LEA ,IMM ,JMP ,JSR ,BZ  ,BNZ ,ENT ,ADJ ,LEV ,LI  ,LC  ,SI  ,SC  ,PSH ,
       OR  ,XOR ,AND ,EQ  ,NE  ,LT  ,GT  ,LE  ,GE  ,SHL ,SHR ,ADD ,SUB ,MUL ,DIV ,MOD ,
       OPEN,READ,CLOS,PRTF,MALC,FREE,MSET,MCMP,EXIT,LIBCALL };

// types
enum { CHAR, INT, PTR };

// identifier offsets (since we can't create an ident struct)
enum { Tk, Hash, Name, Class, Type, Val, HClass, HType, HVal, Idsz };

// --- minimal line-oriented preprocessor -----------------------------------
// Resolves quoted #include (next to the source, then /lib/), registers
// object-like #define constants in the symbol table, and handles conditional
// directives.  Each skipped or directive line emits one newline so line
// numbers in diagnostics stay aligned with the source.
#define PPSRC 32768
#define MAXINC 4
#define MAXIF 16

char *libnames =
  "graphics_taskmngr"
  "lcdui_add_command"
  "lcdui_alert"
  "lcdui_append_button"
  "lcdui_append_choice"
  "lcdui_append_field"
  "lcdui_append_gauge"
  "lcdui_append_image"
  "lcdui_append_spacer"
  "lcdui_append_text"
  "lcdui_choice_append"
  "lcdui_choice_count"
  "lcdui_choice_selected"
  "lcdui_choice_set_selected"
  "lcdui_clear"
  "lcdui_command"
  "lcdui_delete"
  "lcdui_destroy"
  "lcdui_display"
  "lcdui_get_current"
  "lcdui_get_gauge"
  "lcdui_get_label"
  "lcdui_get_text"
  "lcdui_insert_text"
  "lcdui_item_command"
  "lcdui_list_append"
  "lcdui_list_append_image"
  "lcdui_list_selected"
  "lcdui_new"
  "lcdui_set_default_command"
  "lcdui_set_font"
  "lcdui_set_gauge"
  "lcdui_set_label"
  "lcdui_set_layout"
  "lcdui_set_text"
  "lcdui_set_ticker"
  "lcdui_set_title"
  "lcdui_show_alert"
  "lcdui_size"
  "lcdui_vibrate"
  "lcdui_wait_event"
  "opentty_accept"
  "opentty_audio_duration"
  "opentty_audio_load"
  "opentty_audio_pause"
  "opentty_audio_play"
  "opentty_audio_time"
  "opentty_audio_volume"
  "opentty_connect"
  "opentty_copy"
  "opentty_device"
  "opentty_expand_env"
  "opentty_getenv"
  "opentty_getprop"
  "opentty_http_get"
  "opentty_http_open"
  "opentty_http_post"
  "opentty_java_class"
  "opentty_java_midlet"
  "opentty_java_midlet_int"
  "opentty_java_name"
  "opentty_java_thread"
  "opentty_peer"
  "opentty_push_list"
  "opentty_push_pending"
  "opentty_push_register"
  "opentty_push_set_alarm"
  "opentty_push_unregister"
  "opentty_request"
  "opentty_server"
  "opentty_setenv"
  "opentty_setproc"
  "opentty_setstdout"
  "opentty_shell"
  "opentty_socket_reader_start"
  "opentty_socket_reader_stop"
  "opentty_spawn"
  "opentty_su"
  "opentty_waitpid";
int libids[] = {
  1052, 1044, 1072, 1085, 1080, 1041, 1074, 1078, 1077, 1040, 1081, 1084, 1082, 1083, 1049, 1043, 1091, 1051, 1045, 1088, 1076, 1090, 1047, 1092, 1086, 1042, 1079, 1094, 1039, 1087, 1095, 1075, 1058, 1096, 1046, 1073, 1048, 1097, 1093, 1089, 1050, 1126, 1108, 1104, 1106, 1105, 1109, 1107, 1124, 1100, 1128, 1059, 1057, 1101, 1115, 1117, 1116, 1119, 1122, 1123, 1120, 1121, 1127, 1112, 1113, 1110, 1114, 1111, 1103, 1125, 1102, 1053, 1118, 1056, 1064, 1065, 1054, 1129, 1055, 0
};

int ifact[MAXIF], iftake[MAXIF], ifpar[MAXIF], iftop;

int pp_alpha(int c) { return (c>='a'&&c<='z')||(c>='A'&&c<='Z')||c=='_'; }
int pp_alnum(int c) { return pp_alpha(c)||(c>='0'&&c<='9'); }
int pp_hexc(int c) { return (c>='0'&&c<='9')?c-'0':((c>='a'&&c<='f')?c-'a'+10:((c>='A'&&c<='F')?c-'A'+10:-1)); }
int pp_sp(char *s,int i) { while(s[i]==' '||s[i]=='\t'||s[i]=='\r')i++; return i; }
int pp_word(char *s,int i,char *w)
{ int k=0; while(pp_alnum(s[i])&&k<31) w[k++]=s[i++]; w[k]=0; return i; }
int pp_same(char *a,char *b) { int k=0; while(a[k]&&a[k]==b[k])k++; return !a[k]&&!b[k]; }
int pp_hash(char *s) { int h=s[0],k=0; while(pp_alnum(s[k])) h=h*147+s[k++]; return (h<<6)+k; }
int pp_active(void) { return !iftop||ifact[iftop-1]; }
void pp_push(int t,int par)
{ if(iftop>=MAXIF){printf("too many nested #if directives\n");exit(-1);}
  ifact[iftop]=t; iftake[iftop]=t; ifpar[iftop]=par; iftop++; }
int pp_number(char *s,int *v)
{ int n=0,sign=1,k=pp_sp(s,0);
  if(s[k]=='-'){sign=-1;k++;} else if(s[k]=='+')k++;
  if(s[k]=='0'&&(s[k+1]=='x'||s[k+1]=='X')) {
    k+=2; if(pp_hexc(s[k])<0)return 0;
    while(pp_hexc(s[k])>=0) n=n*16+pp_hexc(s[k++]);
  } else {
    if(s[k]<'0'||s[k]>'9')return 0;
    while(s[k]>='0'&&s[k]<='9') n=n*10+s[k++]-'0';
  }
  *v=sign*n; return 1;
}
int pp_defined(char *name)
{ int *s=sym; while(s[Tk]) { if(s[Class]==Num&&pp_same((char *)s[Name],name)) return 1; s+=Idsz; } return 0; }
void pp_define(char *name,int val)
{ int *s=sym,h=pp_hash(name),k=0; char *copy;
  while(s[Tk]) { if(s[Class]==Num&&pp_same((char *)s[Name],name)) {s[Val]=val;return;} s+=Idsz; }
  while(name[k])k++; copy=malloc(k+1);
  if(!copy){printf("out of memory defining macro\n");exit(-1);}
  for(k=0;name[k];k++)copy[k]=name[k]; copy[k]=0;
  s[Tk]=Id; s[Hash]=h; s[Name]=(int)copy; s[Class]=Num; s[Type]=INT; s[Val]=val;
}
int pp_if(char *s)
{ char w[32]; int v=0,neg=0,k;
  s+=pp_sp(s,0); if(s[0]=='!'){neg=1;s+=pp_sp(s,1);}
  k=pp_word(s,0,w);
  if(pp_same(w,"defined")) {
    k=pp_sp(s,k); if(s[k]=='(')k=pp_sp(s,k+1);
    k=pp_word(s,k,w); v=pp_defined(w);
  } else if(!pp_number(s,&v)) { printf("bad #if expression\n"); exit(-1); }
  return neg?!v:v;
}
int load_source(char *path,char *out,int cap,int *used,int depth);
int load_include(char *path,char *name,char *out,int cap,int *used,int depth)
{ int len=0,j; char q[256];
  if(name[0]=='/') return load_source(name,out,cap,used,depth+1);
  while(path[len])len++; while(len&&path[len-1]!='/')len--;
  if(len>=240){printf("include path is too long\n");return 0;}
  for(j=0;j<len;j++)q[j]=path[j];
  for(j=0;name[j]&&len+j<250;j++)q[len+j]=name[j];
  q[len+j]=0;
  { int fd=open(q,0,0); if(fd>=0){close(fd); return load_source(q,out,cap,used,depth+1);} }
  q[0]='/'; q[1]='l'; q[2]='i'; q[3]='b'; q[4]='/';
  for(j=0;name[j]&&5+j<250;j++)q[5+j]=name[j];
  q[5+j]=0;
  return load_source(q,out,cap,used,depth+1);
}
int load_source(char *path,char *out,int cap,int *used,int depth)
{ int fd,n,i,j,k,bol,saved,val; char *b,w[32],arg[256];
  if(depth>MAXINC){printf("include nesting is too deep\n");return 0;}
  b=malloc(PPSRC); if(!b){printf("out of memory reading source\n");return 0;}
  if((fd=open(path,0,0))<0){printf("could not open(%s)\n",path);free(b);return 0;}
  n=read(fd,b,PPSRC-1); close(fd);
  if(n<=0){printf("read() returned %d\n",n);free(b);return 0;}
  b[n]=0; saved=iftop;
  for(i=0;i<n;) {
    j=i; while(j<n&&b[j]!='\n')j++;
    k=j<n?j+1:j;
    bol=pp_sp(b,i);
    if(b[bol]=='#') {
      k=pp_sp(b,pp_word(b,bol+1,w));
      if(pp_same(w,"include")) {
        if(pp_active()) {
          k=pp_sp(b,k);
          if(b[k]!='"'){printf("expected quoted include path\n");free(b);return 0;}
          k++; bol=0; while(b[k]&&b[k]!='"'&&bol<240) arg[bol++]=b[k++];
          arg[bol]=0;
          if(b[k]!='"'){printf("unterminated include path\n");free(b);return 0;}
          if(!load_include(path,arg,out,cap,used,depth)){free(b);return 0;}
        }
      } else if(pp_same(w,"define")) {
        if(pp_active()) {
          k=pp_word(b,k,arg);
          if(arg[0]) pp_define(arg,pp_number(b+k,&val)?val:1);
        }
      } else if(pp_same(w,"ifdef")||pp_same(w,"ifndef")||pp_same(w,"if")) {
        int par=pp_active(),t=par;
        if(pp_same(w,"ifdef")) {pp_word(b,k,arg); t=par&&pp_defined(arg);}
        else if(pp_same(w,"ifndef")) {pp_word(b,k,arg); t=par&&!pp_defined(arg);}
        else t=pp_active()&&pp_if(b+k);
        pp_push(t,par);
      } else if(pp_same(w,"else")) {
        if(!iftop){printf("#else without #if\n");free(b);return 0;}
        ifact[iftop-1]=ifpar[iftop-1]&&!iftake[iftop-1];
        if(ifact[iftop-1])iftake[iftop-1]=1;
      } else if(pp_same(w,"endif")) {
        if(!iftop){printf("#endif without #if\n");free(b);return 0;}
        iftop--;
      }
      if(*used>=cap-1){printf("preprocessed source is too large\n");free(b);return 0;}
      out[(*used)++]='\n';
    } else if(pp_active()) {
      if(*used+k-i>cap-1){printf("preprocessed source is too large\n");free(b);return 0;}
      for(;i<k;i++)out[(*used)++]=b[i];
      continue;
    } else {
      if(*used>=cap-1){printf("preprocessed source is too large\n");free(b);return 0;}
      out[(*used)++]='\n';
    }
    i=k;
  }
  if(iftop!=saved){printf("#if without #endif\n");free(b);return 0;}
  free(b);
  return 1;
}

void next()
{
  char *pp;

  while (tk = *p) {
    ++p;
    if (tk == '\n') {
      if (src) {
        printf("%d: %.*s", line, p - lp, lp);
        lp = p;
        while (le < e) {
          printf("%8.4s", &"LEA ,IMM ,JMP ,JSR ,BZ  ,BNZ ,ENT ,ADJ ,LEV ,LI  ,LC  ,SI  ,SC  ,PSH ,"
                           "OR  ,XOR ,AND ,EQ  ,NE  ,LT  ,GT  ,LE  ,GE  ,SHL ,SHR ,ADD ,SUB ,MUL ,DIV ,MOD ,"
                           "OPEN,READ,CLOS,PRTF,MALC,FREE,MSET,MCMP,EXIT,LIBC,"[*++le * 5]);
          if (*le <= ADJ) printf(" %d\n", *++le); else printf("\n");
        }
      }
      ++line;
    }
    else if (tk == '#') {
      while (*p != 0 && *p != '\n') ++p;
    }
    else if ((tk >= 'a' && tk <= 'z') || (tk >= 'A' && tk <= 'Z') || tk == '_') {
      pp = p - 1;
      while ((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9') || *p == '_')
        tk = tk * 147 + *p++;
      tk = (tk << 6) + (p - pp);
      id = sym;
      while (id[Tk]) {
        if (tk == id[Hash] && !memcmp((char *)id[Name], pp, p - pp)) { tk = id[Tk]; return; }
        id = id + Idsz;
      }
      id[Name] = (int)pp;
      id[Hash] = tk;
      tk = id[Tk] = Id;
      return;
    }
    else if (tk >= '0' && tk <= '9') {
      if (ival = tk - '0') { while (*p >= '0' && *p <= '9') ival = ival * 10 + *p++ - '0'; }
      else if (*p == 'x' || *p == 'X') {
        while ((tk = *++p) && ((tk >= '0' && tk <= '9') || (tk >= 'a' && tk <= 'f') || (tk >= 'A' && tk <= 'F')))
          ival = ival * 16 + (tk & 15) + (tk >= 'A' ? 9 : 0);
      }
      else { while (*p >= '0' && *p <= '7') ival = ival * 8 + *p++ - '0'; }
      tk = Num;
      return;
    }
    else if (tk == '/') {
      if (*p == '/') {
        ++p;
        while (*p != 0 && *p != '\n') ++p;
      }
      else {
        tk = Div;
        return;
      }
    }
    else if (tk == '\'' || tk == '"') {
      pp = data;
      while (*p != 0 && *p != tk) {
        if ((ival = *p++) == '\\') {
          if ((ival = *p++) == 'n') ival = '\n';
        }
        if (tk == '"') *data++ = ival;
      }
      ++p;
      if (tk == '"') ival = (int)pp; else tk = Num;
      return;
    }
    else if (tk == '=') { if (*p == '=') { ++p; tk = Eq; } else tk = Assign; return; }
    else if (tk == '+') { if (*p == '+') { ++p; tk = Inc; } else tk = Add; return; }
    else if (tk == '-') { if (*p == '-') { ++p; tk = Dec; } else tk = Sub; return; }
    else if (tk == '!') { if (*p == '=') { ++p; tk = Ne; } return; }
    else if (tk == '<') { if (*p == '=') { ++p; tk = Le; } else if (*p == '<') { ++p; tk = Shl; } else tk = Lt; return; }
    else if (tk == '>') { if (*p == '=') { ++p; tk = Ge; } else if (*p == '>') { ++p; tk = Shr; } else tk = Gt; return; }
    else if (tk == '|') { if (*p == '|') { ++p; tk = Lor; } else tk = Or; return; }
    else if (tk == '&') { if (*p == '&') { ++p; tk = Lan; } else tk = And; return; }
    else if (tk == '^') { tk = Xor; return; }
    else if (tk == '%') { tk = Mod; return; }
    else if (tk == '*') { tk = Mul; return; }
    else if (tk == '[') { tk = Brak; return; }
    else if (tk == '?') { tk = Cond; return; }
    else if (tk == '~' || tk == ';' || tk == '{' || tk == '}' || tk == '(' || tk == ')' || tk == ']' || tk == ',' || tk == ':') return;
  }
}

void expr(int lev)
{
  int t, *d;

  if (!tk) { printf("%d: unexpected eof in expression\n", line); exit(-1); }
  else if (tk == Num) { *++e = IMM; *++e = ival; next(); ty = INT; }
  else if (tk == '"') {
    *++e = IMM; *++e = ival; next();
    while (tk == '"') next();
    data = (char *)((int)data + sizeof(int) & -sizeof(int)); ty = PTR;
  }
  else if (tk == Sizeof) {
    next(); if (tk == '(') next(); else { printf("%d: open paren expected in sizeof\n", line); exit(-1); }
    ty = INT; if (tk == Int) next(); else if (tk == Char) { next(); ty = CHAR; }
    while (tk == Mul) { next(); ty = ty + PTR; }
    if (tk == ')') next(); else { printf("%d: close paren expected in sizeof\n", line); exit(-1); }
    *++e = IMM; *++e = (ty == CHAR) ? sizeof(char) : sizeof(int);
    ty = INT;
  }
  else if (tk == Id) {
    d = id; next();
    if (tk == '(') {
      next();
      t = 0;
      while (tk != ')') { expr(Assign); *++e = PSH; ++t; if (tk == ',') next(); }
      next();
      if (d[Class] == Sys) *++e = d[Val];
      else if (d[Class] == Lib) { *++e = LIBCALL; *++e = d[Val]; *++e = t; }
      else if (d[Class] == Fun) { *++e = JSR; *++e = d[Val]; }
      else { printf("%d: bad function call\n", line); exit(-1); }
      if (t) { *++e = ADJ; *++e = t; }
      ty = d[Type];
    }
    else if (d[Class] == Num) { *++e = IMM; *++e = d[Val]; ty = INT; }
    else {
      if (d[Class] == Loc) { *++e = LEA; *++e = loc - d[Val]; }
      else if (d[Class] == Glo) { *++e = IMM; *++e = d[Val]; }
      else { printf("%d: undefined variable\n", line); exit(-1); }
      *++e = ((ty = d[Type]) == CHAR) ? LC : LI;
    }
  }
  else if (tk == '(') {
    next();
    if (tk == Int || tk == Char) {
      t = (tk == Int) ? INT : CHAR; next();
      while (tk == Mul) { next(); t = t + PTR; }
      if (tk == ')') next(); else { printf("%d: bad cast\n", line); exit(-1); }
      expr(Inc);
      ty = t;
    }
    else {
      expr(Assign);
      if (tk == ')') next(); else { printf("%d: close paren expected\n", line); exit(-1); }
    }
  }
  else if (tk == Mul) {
    next(); expr(Inc);
    if (ty > INT) ty = ty - PTR; else { printf("%d: bad dereference\n", line); exit(-1); }
    *++e = (ty == CHAR) ? LC : LI;
  }
  else if (tk == And) {
    next(); expr(Inc);
    if (*e == LC || *e == LI) --e; else { printf("%d: bad address-of\n", line); exit(-1); }
    ty = ty + PTR;
  }
  else if (tk == '!') { next(); expr(Inc); *++e = PSH; *++e = IMM; *++e = 0; *++e = EQ; ty = INT; }
  else if (tk == '~') { next(); expr(Inc); *++e = PSH; *++e = IMM; *++e = -1; *++e = XOR; ty = INT; }
  else if (tk == Add) { next(); expr(Inc); ty = INT; }
  else if (tk == Sub) {
    next(); *++e = IMM;
    if (tk == Num) { *++e = -ival; next(); } else { *++e = -1; *++e = PSH; expr(Inc); *++e = MUL; }
    ty = INT;
  }
  else if (tk == Inc || tk == Dec) {
    t = tk; next(); expr(Inc);
    if (*e == LC) { *e = PSH; *++e = LC; }
    else if (*e == LI) { *e = PSH; *++e = LI; }
    else { printf("%d: bad lvalue in pre-increment\n", line); exit(-1); }
    *++e = PSH;
    *++e = IMM; *++e = (ty > PTR) ? sizeof(int) : sizeof(char);
    *++e = (t == Inc) ? ADD : SUB;
    *++e = (ty == CHAR) ? SC : SI;
  }
  else { printf("%d: bad expression\n", line); exit(-1); }

  while (tk >= lev) { // "precedence climbing" or "Top Down Operator Precedence" method
    t = ty;
    if (tk == Assign) {
      next();
      if (*e == LC || *e == LI) *e = PSH; else { printf("%d: bad lvalue in assignment\n", line); exit(-1); }
      expr(Assign); *++e = ((ty = t) == CHAR) ? SC : SI;
    }
    else if (tk == Cond) {
      next();
      *++e = BZ; d = ++e;
      expr(Assign);
      if (tk == ':') next(); else { printf("%d: conditional missing colon\n", line); exit(-1); }
      *d = (int)(e + 3); *++e = JMP; d = ++e;
      expr(Cond);
      *d = (int)(e + 1);
    }
    else if (tk == Lor) { next(); *++e = BNZ; d = ++e; expr(Lan); *d = (int)(e + 1); ty = INT; }
    else if (tk == Lan) { next(); *++e = BZ;  d = ++e; expr(Or);  *d = (int)(e + 1); ty = INT; }
    else if (tk == Or)  { next(); *++e = PSH; expr(Xor); *++e = OR;  ty = INT; }
    else if (tk == Xor) { next(); *++e = PSH; expr(And); *++e = XOR; ty = INT; }
    else if (tk == And) { next(); *++e = PSH; expr(Eq);  *++e = AND; ty = INT; }
    else if (tk == Eq)  { next(); *++e = PSH; expr(Lt);  *++e = EQ;  ty = INT; }
    else if (tk == Ne)  { next(); *++e = PSH; expr(Lt);  *++e = NE;  ty = INT; }
    else if (tk == Lt)  { next(); *++e = PSH; expr(Shl); *++e = LT;  ty = INT; }
    else if (tk == Gt)  { next(); *++e = PSH; expr(Shl); *++e = GT;  ty = INT; }
    else if (tk == Le)  { next(); *++e = PSH; expr(Shl); *++e = LE;  ty = INT; }
    else if (tk == Ge)  { next(); *++e = PSH; expr(Shl); *++e = GE;  ty = INT; }
    else if (tk == Shl) { next(); *++e = PSH; expr(Add); *++e = SHL; ty = INT; }
    else if (tk == Shr) { next(); *++e = PSH; expr(Add); *++e = SHR; ty = INT; }
    else if (tk == Add) {
      next(); *++e = PSH; expr(Mul);
      if ((ty = t) > PTR) { *++e = PSH; *++e = IMM; *++e = sizeof(int); *++e = MUL;  }
      *++e = ADD;
    }
    else if (tk == Sub) {
      next(); *++e = PSH; expr(Mul);
      if (t > PTR && t == ty) { *++e = SUB; *++e = PSH; *++e = IMM; *++e = sizeof(int); *++e = DIV; ty = INT; }
      else if ((ty = t) > PTR) { *++e = PSH; *++e = IMM; *++e = sizeof(int); *++e = MUL; *++e = SUB; }
      else *++e = SUB;
    }
    else if (tk == Mul) { next(); *++e = PSH; expr(Inc); *++e = MUL; ty = INT; }
    else if (tk == Div) { next(); *++e = PSH; expr(Inc); *++e = DIV; ty = INT; }
    else if (tk == Mod) { next(); *++e = PSH; expr(Inc); *++e = MOD; ty = INT; }
    else if (tk == Inc || tk == Dec) {
      if (*e == LC) { *e = PSH; *++e = LC; }
      else if (*e == LI) { *e = PSH; *++e = LI; }
      else { printf("%d: bad lvalue in post-increment\n", line); exit(-1); }
      *++e = PSH; *++e = IMM; *++e = (ty > PTR) ? sizeof(int) : sizeof(char);
      *++e = (tk == Inc) ? ADD : SUB;
      *++e = (ty == CHAR) ? SC : SI;
      *++e = PSH; *++e = IMM; *++e = (ty > PTR) ? sizeof(int) : sizeof(char);
      *++e = (tk == Inc) ? SUB : ADD;
      next();
    }
    else if (tk == Brak) {
      next(); *++e = PSH; expr(Assign);
      if (tk == ']') next(); else { printf("%d: close bracket expected\n", line); exit(-1); }
      if (t > PTR) { *++e = PSH; *++e = IMM; *++e = sizeof(int); *++e = MUL;  }
      else if (t < PTR) { printf("%d: pointer type expected\n", line); exit(-1); }
      *++e = ADD;
      *++e = ((ty = t - PTR) == CHAR) ? LC : LI;
    }
    else { printf("%d: compiler error tk=%d\n", line, tk); exit(-1); }
  }
}

void stmt()
{
  int *a, *b;

  if (tk == If) {
    next();
    if (tk == '(') next(); else { printf("%d: open paren expected\n", line); exit(-1); }
    expr(Assign);
    if (tk == ')') next(); else { printf("%d: close paren expected\n", line); exit(-1); }
    *++e = BZ; b = ++e;
    stmt();
    if (tk == Else) {
      *b = (int)(e + 3); *++e = JMP; b = ++e;
      next();
      stmt();
    }
    *b = (int)(e + 1);
  }
  else if (tk == While) {
    next();
    a = e + 1;
    if (tk == '(') next(); else { printf("%d: open paren expected\n", line); exit(-1); }
    expr(Assign);
    if (tk == ')') next(); else { printf("%d: close paren expected\n", line); exit(-1); }
    *++e = BZ; b = ++e;
    stmt();
    *++e = JMP; *++e = (int)a;
    *b = (int)(e + 1);
  }
  else if (tk == Return) {
    next();
    if (tk != ';') expr(Assign);
    *++e = LEV;
    if (tk == ';') next(); else { printf("%d: semicolon expected\n", line); exit(-1); }
  }
  else if (tk == '{') {
    next();
    while (tk != '}') stmt();
    next();
  }
  else if (tk == ';') {
    next();
  }
  else {
    expr(Assign);
    if (tk == ';') next(); else { printf("%d: semicolon expected\n", line); exit(-1); }
  }
}

int main(int argc, char **argv)
{
  opentty_setproc("name", "c4");
  int bt, ty, poolsz, *idmain;
  int *pc, *sp, *bp, a, cycle; // vm registers
  int i, *t; // temps

  --argc; ++argv;
  if (argc > 0 && **argv == '-' && (*argv)[1] == 's') { src = 1; --argc; ++argv; }
  if (argc > 0 && **argv == '-' && (*argv)[1] == 'd') { debug = 1; --argc; ++argv; }
  if (argc < 1) { printf("usage: c4 [-s] [-d] file ...\n"); return -1; }

  poolsz = 60*1024; // 5 pools fit in the 1MB emulator heap
  if (!(sym = malloc(poolsz))) { printf("could not malloc(%d) symbol area\n", poolsz); return -1; }
  if (!(le = e = malloc(poolsz))) { printf("could not malloc(%d) text area\n", poolsz); return -1; }
  if (!(data = malloc(poolsz))) { printf("could not malloc(%d) data area\n", poolsz); return -1; }
  if (!(sp = malloc(poolsz))) { printf("could not malloc(%d) stack area\n", poolsz); return -1; }

  memset(sym,  0, poolsz);
  memset(e,    0, poolsz);
  memset(data, 0, poolsz);

  p = "char else enum if int return sizeof while "
      "open read close printf malloc free memset memcmp exit void main";
  i = Char; while (i <= While) { next(); id[Tk] = i++; } // add keywords to symbol table
  i = OPEN; while (i <= EXIT) { next(); id[Class] = Sys; id[Type] = INT; id[Val] = i++; } // add library to symbol table
  p = libnames;
  for (i = 0; libids[i]; i++) { next(); id[Class] = Lib; id[Type] = INT; id[Val] = libids[i]; }
  next(); id[Tk] = Char; // handle void type
  next(); idmain = id; // keep track of main

  if (!(lp = p = malloc(poolsz))) { printf("could not malloc(%d) source area\n", poolsz); return -1; }
  i = 0;
  if (!load_source(*argv, p, poolsz, &i, 0)) return -1;
  p[i] = 0;

  // parse declarations
  line = 1;
  next();
  while (tk) {
    bt = INT; // basetype
    if (tk == Int) next();
    else if (tk == Char) { next(); bt = CHAR; }
    else if (tk == Enum) {
      next();
      if (tk != '{') next();
      if (tk == '{') {
        next();
        i = 0;
        while (tk != '}') {
          if (tk != Id) { printf("%d: bad enum identifier %d\n", line, tk); return -1; }
          next();
          if (tk == Assign) {
            next();
            if (tk != Num) { printf("%d: bad enum initializer\n", line); return -1; }
            i = ival;
            next();
          }
          id[Class] = Num; id[Type] = INT; id[Val] = i++;
          if (tk == ',') next();
        }
        next();
      }
    }
    while (tk != ';' && tk != '}') {
      ty = bt;
      while (tk == Mul) { next(); ty = ty + PTR; }
      if (tk != Id) { printf("%d: bad global declaration\n", line); return -1; }
      if (id[Class]) { printf("%d: duplicate global definition\n", line); return -1; }
      next();
      id[Type] = ty;
      if (tk == '(') { // function
        id[Class] = Fun;
        id[Val] = (int)(e + 1);
        next(); i = 0;
        while (tk != ')') {
          ty = INT;
          if (tk == Int) next();
          else if (tk == Char) { next(); ty = CHAR; }
          while (tk == Mul) { next(); ty = ty + PTR; }
          if (tk != Id) { printf("%d: bad parameter declaration\n", line); return -1; }
          if (id[Class] == Loc) { printf("%d: duplicate parameter definition\n", line); return -1; }
          id[HClass] = id[Class]; id[Class] = Loc;
          id[HType]  = id[Type];  id[Type] = ty;
          id[HVal]   = id[Val];   id[Val] = i++;
          next();
          if (tk == ',') next();
        }
        next();
        if (tk != '{') { printf("%d: bad function definition\n", line); return -1; }
        loc = ++i;
        next();
        while (tk == Int || tk == Char) {
          bt = (tk == Int) ? INT : CHAR;
          next();
          while (tk != ';') {
            ty = bt;
            while (tk == Mul) { next(); ty = ty + PTR; }
            if (tk != Id) { printf("%d: bad local declaration\n", line); return -1; }
            if (id[Class] == Loc) { printf("%d: duplicate local definition\n", line); return -1; }
            id[HClass] = id[Class]; id[Class] = Loc;
            id[HType]  = id[Type];  id[Type] = ty;
            id[HVal]   = id[Val];   id[Val] = ++i;
            next();
            if (tk == ',') next();
          }
          next();
        }
        *++e = ENT; *++e = i - loc;
        while (tk != '}') stmt();
        *++e = LEV;
        id = sym; // unwind symbol table locals
        while (id[Tk]) {
          if (id[Class] == Loc) {
            id[Class] = id[HClass];
            id[Type] = id[HType];
            id[Val] = id[HVal];
          }
          id = id + Idsz;
        }
      }
      else {
        id[Class] = Glo;
        id[Val] = (int)data;
        data = data + sizeof(int);
      }
      if (tk == ',') next();
    }
    next();
  }

  if (!(pc = (int *)idmain[Val])) { printf("main() not defined\n"); return -1; }
  if (src) return 0;

  // setup stack
  bp = sp = (int *)((int)sp + poolsz);
  *--sp = EXIT; // call exit if main returns
  *--sp = PSH; t = sp;
  *--sp = argc;
  *--sp = (int)argv;
  *--sp = (int)t;

  // run...
  cycle = 0;
  while (1) {
    i = *pc++; ++cycle;
    if (debug) {
      printf("%d> %.4s", cycle,
        &"LEA ,IMM ,JMP ,JSR ,BZ  ,BNZ ,ENT ,ADJ ,LEV ,LI  ,LC  ,SI  ,SC  ,PSH ,"
         "OR  ,XOR ,AND ,EQ  ,NE  ,LT  ,GT  ,LE  ,GE  ,SHL ,SHR ,ADD ,SUB ,MUL ,DIV ,MOD ,"
         "OPEN,READ,CLOS,PRTF,MALC,FREE,MSET,MCMP,EXIT,LIBC,"[i * 5]);
      if (i <= ADJ) printf(" %d\n", *pc); else printf("\n");
    }
    if      (i == LEA) a = (int)(bp + *pc++);                             // load local address
    else if (i == IMM) a = *pc++;                                         // load global address or immediate
    else if (i == JMP) pc = (int *)*pc;                                   // jump
    else if (i == JSR) { *--sp = (int)(pc + 1); pc = (int *)*pc; }        // jump to subroutine
    else if (i == BZ)  pc = a ? pc + 1 : (int *)*pc;                      // branch if zero
    else if (i == BNZ) pc = a ? (int *)*pc : pc + 1;                      // branch if not zero
    else if (i == ENT) { *--sp = (int)bp; bp = sp; sp = sp - *pc++; }     // enter subroutine
    else if (i == ADJ) sp = sp + *pc++;                                   // stack adjust
    else if (i == LEV) { sp = bp; bp = (int *)*sp++; pc = (int *)*sp++; } // leave subroutine
    else if (i == LI)  a = *(int *)a;                                     // load int
    else if (i == LC)  a = *(char *)a;                                    // load char
    else if (i == SI)  *(int *)*sp++ = a;                                 // store int
    else if (i == SC)  a = *(char *)*sp++ = a;                            // store char
    else if (i == PSH) *--sp = a;                                         // push

    else if (i == OR)  a = *sp++ |  a;
    else if (i == XOR) a = *sp++ ^  a;
    else if (i == AND) a = *sp++ &  a;
    else if (i == EQ)  a = *sp++ == a;
    else if (i == NE)  a = *sp++ != a;
    else if (i == LT)  a = *sp++ <  a;
    else if (i == GT)  a = *sp++ >  a;
    else if (i == LE)  a = *sp++ <= a;
    else if (i == GE)  a = *sp++ >= a;
    else if (i == SHL) a = *sp++ << a;
    else if (i == SHR) a = *sp++ >> a;
    else if (i == ADD) a = *sp++ +  a;
    else if (i == SUB) a = *sp++ -  a;
    else if (i == MUL) a = *sp++ *  a;
    else if (i == DIV) a = *sp++ /  a;
    else if (i == MOD) a = *sp++ %  a;

    else if (i == OPEN) a = open((char *)sp[1], *sp, 0);
    else if (i == READ) a = read(sp[2], (char *)sp[1], *sp);
    else if (i == CLOS) a = close(*sp);
    else if (i == PRTF) { t = sp + pc[1]; a = printf((char *)t[-1], t[-2], t[-3], t[-4], t[-5], t[-6]); }
    else if (i == MALC) a = (int)malloc(*sp);
    else if (i == FREE) free((void *)*sp);
    else if (i == MSET) a = (int)memset((char *)sp[2], sp[1], *sp);
    else if (i == MCMP) a = memcmp((char *)sp[2], (char *)sp[1], *sp);
    else if (i == LIBCALL) {
      int id = *pc++, n = *pc++, args[7], k;
      for (k = 0; k < 7; k++) args[k] = 0;
      for (k = 0; k < n && k < 7; k++) args[k] = sp[n - 1 - k];
      a = opentty_call(id, args);
    }
    else if (i == EXIT) { printf("exit(%d) cycle = %d\n", *sp, cycle); return *sp; }
    else { printf("unknown instruction = %d! cycle = %d\n", i, cycle); return -1; }
  }
}