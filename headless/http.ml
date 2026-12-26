(* HTTP/TLS and SSE transport port. curl is a short-lived native transport,
   configured over stdin so credentials never appear in process arguments. *)
open Common
let is_token_char = function
  | '!' | '#' | '$' | '%' | '&' | '\'' | '*' | '+' | '-' | '.' | '^' | '_' | '`' | '|' | '~'
  | '0'..'9' | 'A'..'Z' | 'a'..'z' -> true
  | _ -> false

let check_header (k, v) =
  check (k <> "" && String.for_all is_token_char k) "invalid HTTP header name";
  check (not (String.contains v '\000') && not (String.contains v '\r') && not (String.contains v '\n')) "invalid HTTP header value"

let quoted s =
  check (not(String.contains s '\000') && not(String.contains s '\r') && not(String.contains s '\n')) "invalid HTTP configuration";
  "\""^String.concat "\\\"" (String.split_on_char '"' (String.concat "\\\\" (String.split_on_char '\\' s)))^"\""

(* One reading of a URL: the host checked below is the host curl connects to,
   because curl is given the URL rebuilt from these parts and never the
   original text. *)
type url={scheme:string;host:string;port:int;target:string}
let is_digit c=c>='0' && c<='9'
let default_port scheme=if scheme="https" then 443 else 80
let bracketed host=if String.contains host ':' then "["^host^"]" else host
let host_port u=bracketed u.host^":"^string_of_int u.port
let text_of u=u.scheme^"://"^bracketed u.host^(if u.port=default_port u.scheme then "" else ":"^string_of_int u.port)^u.target

let ipv4 host=match String.split_on_char '.' host with
  | [_;_;_;_] as parts when List.for_all(fun p->
      p<>"" && String.length p<=3 && String.for_all is_digit p && (p="0" || p.[0]<>'0') && int_of_string p<=255)parts->
      Some(List.map int_of_string parts)
  | _->None

let parse url=
  let bad()=invalid_arg "invalid HTTP endpoint" in
  if not(String.for_all(fun c->c>' ' && c<>'\127')url) then bad();
  let scheme,start=if String.starts_with ~prefix:"https://" url then "https",8
    else if String.starts_with ~prefix:"http://" url then "http",7
    else invalid_arg "HTTP(S) URL required" in
  let size=String.length url in
  let rec finish i=if i<size && not(List.mem url.[i]['/';'?';'#';'\\']) then finish(i+1) else i in
  let stop=finish start in
  let authority=String.sub url start(stop-start) and rest=String.sub url stop(size-stop) in
  if String.contains rest '#' || String.starts_with ~prefix:"\\" rest then bad();
  let split_port s=match String.index_opt s ':' with
    | None->s,default_port scheme
    | Some i->
        let digits=String.sub s(i+1)(String.length s-i-1) in
        if digits="" || String.length digits>5 || not(String.for_all is_digit digits) then bad();
        String.sub s 0 i,int_of_string digits in
  let host,port=
    if String.starts_with ~prefix:"[" authority then (
      let close=match String.index_opt authority ']' with Some i->i|None->bad() in
      let address=String.sub authority 1(close-1) in
      let after,port=split_port(String.sub authority(close+1)(String.length authority-close-1)) in
      if after<>"" || not(String.contains address ':')
        || not(String.for_all(fun c->is_digit c || c=':' || c='.' || c>='a'&&c<='f' || c>='A'&&c<='F')address) then bad();
      (match Unix.inet_addr_of_string address with a->Unix.string_of_inet_addr a|exception Failure _->bad()),port)
    else (
      let name,port=split_port authority in
      let name=String.lowercase_ascii name in
      let name=if String.ends_with ~suffix:"." name then String.sub name 0(String.length name-1)else name in
      let labels=String.split_on_char '.' name in
      if String.length name>253 || not(List.for_all(fun l->l<>"" && String.length l<=63
        && String.for_all(fun c->is_digit c || c>='a'&&c<='z' || c='-' || c='_')l)labels) then bad();
      (* a name whose last label is a number is an address to some resolvers
         (0x7f.1, 2130706433): only the usual four numbers are accepted *)
      let last=List.nth labels(List.length labels-1) in
      if (String.for_all is_digit last || String.starts_with ~prefix:"0x" last) && ipv4 name=None then bad();
      name,port) in
  if port<1 || port>65535 then bad();
  {scheme;host;port;target=(if String.starts_with ~prefix:"/" rest then rest else "/"^rest)}

let public_ipv4=function
  | [a;b;c;d]->
      not(a=0 || a=10 || a=127 || a>=224
        || (a=100 && b>=64 && b<=127) || (a=169 && b=254) || (a=172 && b>=16 && b<=31) || (a=192 && b=168)
        || (a=192 && b=0 && (c=0 || c=2)) || (a=192 && b=88 && c=99) || (a=198 && (b=18 || b=19))
        || (a=198 && b=51 && c=100) || (a=203 && b=0 && c=113)
        || (a=168 && b=63 && c=129 && d=16) (* Azure's platform address *))
  | _->false
(* The eight groups of an IPv6 address as [Unix.string_of_inet_addr] writes it. *)
let ipv6_groups address=
  let groups s=if s="" then [] else List.concat_map(fun part->match ipv4 part with
    | Some[a;b;c;d]->[a*256+b;c*256+d]
    | _->[int_of_string("0x"^part)])(String.split_on_char ':' s) in
  match Str.bounded_split_delim(Str.regexp_string "::")address 2 with
  | [head;tail]->
      let head=groups head and tail=groups tail in
      head@List.init(8-List.length head-List.length tail)(fun _->0)@tail
  | _->groups address
let public_address address=
  if not(String.contains address ':') then (match ipv4 address with Some a->public_ipv4 a|None->false) else
  match ipv6_groups address with
  | [0x64;0xff9b;0;0;0;0;high;low]-> (* a translated IPv4 address *)
      public_ipv4[high lsr 8;high land 255;low lsr 8;low land 255]
  | first::second::_->
      first land 0xe000=0x2000 && first<>0x2002 (* 6to4 *)
      && not(first=0x2001 && (second=0 (* Teredo *) || second=0xdb8)) && not(first=0x3fff && second<0x1000)
  | _->false

(* curl's own settings, for when the guard is off and a proxy may be used *)
let proxy_names=["http_proxy";"https_proxy";"all_proxy";"no_proxy";"HTTPS_PROXY";"ALL_PROXY";"NO_PROXY"]
let resolve=ref(fun host->
  List.filter_map(fun info->match info.Unix.ai_addr with
    | Unix.ADDR_INET(a,_)->Some(Unix.string_of_inet_addr a)|_->None)
    (Unix.getaddrinfo host ""[Unix.AI_SOCKTYPE Unix.SOCK_STREAM]))

(* The curl configuration that names a URL. Unless the operator turned the
   guard off, the host's addresses are looked up here, once: each must be a
   public one, or the endpoint one the operator listed, and curl is told to
   connect to them, so that a later answer of the name server changes nothing. *)
let guard u=
  let url="url = "^quoted(text_of u) in
  if env "OL_HEADLESS_ALLOW_PRIVATE_NET" ""="1" then [url] else (
    let listed=List.exists(fun entry->String.lowercase_ascii(String.trim entry)=host_port u)
      (String.split_on_char ','(env "OL_HEADLESS_ALLOW_INTERNAL" "")) in
    let literal=String.contains u.host ':' || ipv4 u.host<>None in
    let refused="private or loopback HTTP endpoint refused" in
    check(listed || u.host<>"localhost" && not(String.ends_with ~suffix:".localhost" u.host))refused;
    let addresses=if literal then [u.host] else try !resolve u.host with _->[] in
    check(addresses<>[])"HTTP endpoint has no known address";
    check(listed || List.for_all public_address addresses)refused;
    url::"noproxy = \"*\""::
    if literal then [] else
      ["resolve = "^quoted(u.host^":"^string_of_int u.port^":"^String.concat ","(List.map bracketed addresses))])

(* Headers that say nothing about who asks; the caller's others stay with the
   origin they were given for. *)
let impersonal=["accept";"accept-language";"content-type";"user-agent"]
let request jobs ~url ?body ?(headers=[]) ?(redirects=false) ~limit ~timeout consume =
  let first=parse url and until=Unix.gettimeofday()+.float timeout in
  List.iter check_header headers;
  let scratch=ref [] in
  let temporary suffix=let p=Filename.temp_file "ol-request-" suffix in scratch:=p:: !scratch;p in
  (* curl does not follow redirects: each hop is read and guarded here. *)
  let rec hop count u headers body=
    let left=until-.Unix.gettimeofday() in check(left>0.)"HTTP timeout";
    let named=guard u in
    let answer=if redirects then Some(temporary ".location") else None in
    let c=Process.spawn ?stderr_path:answer ~names:proxy_names ~cwd:"/tmp" ~timeout:left [|"curl";"-q";"--config";"-"|] in
    let wire=ref 0 and tail=ref "" in
    (* the body of a redirect is not the caller's: hold a body back until its
       status is known, or until it is too long for a redirect's *)
    let held=if redirects then Some(Buffer.create 1024) else None and passing=ref(not redirects) in
    let release()=if not !passing then (passing:=true;Option.iter(fun b->consume(Buffer.contents b))held) in
    let take chunk=match held with
      | Some b when not !passing->Buffer.add_string b chunk;if Buffer.length b>65536 then release()
      | _->consume chunk in
    protect(fun()->
      c.Process.consume <- (fun chunk->
        let all= !tail^chunk in let n=max 0 (String.length all-4) in
        tail:=String.sub all n (String.length all-n);
        if n>0 then (wire:= !wire+n;check(!wire<=limit) "HTTP response byte cap";take(String.sub all 0 n)));
      let cfg=["silent";"show-error";"no-buffer";"globoff";
               "write-out = \"\\n%{http_code}"^(if redirects then "%{stderr}\\n%{redirect_url}" else "")^"\"";
               "proto = \"=http,https\"";"connect-timeout = 10";"max-time = "^string_of_int(max 1(int_of_float(ceil left)))]
        @ named @ List.map(fun(k,v)->"header = "^quoted(k^": "^v)) headers
        @ (match body with None->[]|Some p->["request = \"POST\"";"data-binary = "^quoted("@"^p)]) in
      Process.write jobs c (String.concat "\n" cfg^"\n");Process.close_input c;
      Process.wait jobs c;
      check (not c.timed_out) "HTTP timeout";
      check (c.exit=Some 0) "native HTTP transport failed";
      check(String.length !tail=4 && (!tail).[0]='\n') "missing HTTP status") (fun()->Process.stop c);
    let status=int_of_string(String.sub !tail 1 3) in
    let location=match answer with
      | Some p when List.mem status[301;302;303;307;308]->
          let lines=String.split_on_char '\n'(read_file ~limit:65536 p) in
          let line=String.trim(List.nth lines(List.length lines-1)) in
          List.hd(String.split_on_char '#' line)
      | _->"" in
    if location="" then (
      release();check(status>=200 && status<300) ("HTTP "^string_of_int status);status)
    else (
      check(not !passing)"redirect answer too long";check(count<5)"too many HTTP redirects";
      let next=parse location in
      let same=(next.scheme,next.host,next.port)=(u.scheme,u.host,u.port) and keep=status>=307 in
      let headers=List.filter(fun(k,_)->let k=String.lowercase_ascii k in
        (same || List.mem k impersonal) && (keep || not(String.starts_with ~prefix:"content-" k || k="transfer-encoding")))headers in
      hop(count+1)next headers(if keep then body else None)) in
  protect(fun()->
    hop 0 first headers(Option.map(fun text->let p=temporary ".body" in write_file p text;p)body))
    (fun()->List.iter(fun p->try Unix.unlink p with _->()) !scratch)
