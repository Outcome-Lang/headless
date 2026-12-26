open Olhost
open Common
let count=ref 0 and failed=ref 0
let test name f=incr count;try f()with e->incr failed;Printf.printf"FAIL %s: %s\n%!"name(Printexc.to_string e)
exception Accepted
let rejects f=match f()with _->raise Accepted|exception Invalid_argument _|exception Failure _|exception Sqlite3.Error _->()
(* A small web server of our own on 127.0.0.1. It keeps every request it gets
   (as FILE.N) and answers by path. *)
let web_server log=
  let listener=Unix.socket ~cloexec:true Unix.PF_INET Unix.SOCK_STREAM 0 in
  Unix.bind listener(Unix.ADDR_INET(Unix.inet_addr_loopback,0));Unix.listen listener 16;
  let port=match Unix.getsockname listener with Unix.ADDR_INET(_,p)->p|_->assert false in
  let answer path=
    let redirect status location="HTTP/1.1 "^status^" Moved\r\nLocation: "^location^"\r\n","moved" in
    match String.split_on_char '=' path with
    | ["/to";status;location]->redirect status location
    | ["/loop"]->redirect "302" "/loop"
    | ["/streamed"]->"HTTP/1.1 200 OK\r\n","body of /streamed\n"
    | _->"HTTP/1.1 200 OK\r\n","body of "^path in
  let serve number client=
    let bytes=Bytes.create 65536 and got=Buffer.create 1024 in
    let rec read()=
      let text=Buffer.contents got in
      let complete=match Str.search_forward(Str.regexp_string "\r\n\r\n")text 0 with
        | exception Not_found->false
        | off->
            let size=match Str.search_forward(Str.regexp_case_fold "content-length: *\\([0-9]+\\)")text 0 with
              | exception Not_found->0|_->int_of_string(Str.matched_group 1 text) in
            String.length text>=off+4+size in
      if not complete then(let n=Unix.read client bytes 0 65536 in if n>0 then(Buffer.add_subbytes got bytes 0 n;read())) in
    read();
    let text=Buffer.contents got in write_file(log^"."^string_of_int number)text;
    let path=match String.split_on_char ' ' text with _::p::_->p|_->"" in
    let head,body=answer path in
    let reply=Printf.sprintf"%sContent-Length: %d\r\nConnection: close\r\n\r\n%s"head(String.length body)body in
    ignore(Unix.write_substring client reply 0(String.length reply)) in
  match Unix.fork()with
  | 0->
      let number=ref 0 in
      while true do
        let client,_=Unix.accept listener in incr number;
        (try serve !number client with _->());Unix.close client
      done;Unix._exit 0
  | pid->Unix.close listener;pid,port
let ()=
  let directory=Filename.temp_file"ol-headless-check-" ""in Unix.unlink directory;Unix.mkdir directory 0o700;
  let ports=Ports.create["test",directory]in
  let call name fields=Ports.perform ports name(obj fields)in
  protect(fun()->
    test"duplicate JSON keys"(fun()->rejects(fun()->Json_fields.parse"{\"x\":1,\"x\":2}"));
    test"JSON pointer escaping"(fun()->assert(Json_fields.select"/a~1b/~0key"(Json_fields.parse"{\"a/b\":{\"~key\":7}}")=num 7));
    test"JSON depth cap"(fun()->rejects(fun()->Json_fields.parse(String.make 40 '['^"0"^String.make 40 ']')));
    test"path traversal"(fun()->rejects(fun()->call"file.read"["path",str"test:../outside"]));
    test"symlink refusal"(fun()->Unix.symlink"/tmp"(Filename.concat directory"link");
      rejects(fun()->call"file.read"["path",str"test:link/anything"]));
    test"atomic write and CAS"(fun()->
      ignore(call"file.write"["path",str"test:a.txt";"text",str"original";"expected",`Null]);
      rejects(fun()->call"file.write"["path",str"test:a.txt";"text",str"wrong";"expected",`Null]);
      assert(text(get"text"(call"file.read"["path",str"test:a.txt"]))="original"));
    test"snapshot integrity and conflict"(fun()->
      let snapshot=call"blob.capture"["directory",str"test:blobs";"path",str"test:a.txt"]in
      ignore(call"file.write"["path",str"test:a.txt";"text",str"external"]);
      rejects(fun()->call"blob.restore"["directory",str"test:blobs";"path",str"test:a.txt";"sha256",get"sha256"snapshot;"expected",get"sha256"snapshot]);
      ignore(call"blob.restore"["directory",str"test:blobs";"path",str"test:a.txt";"sha256",get"sha256"snapshot;"expected",str(sha"external")]);
      assert(text(get"text"(call"file.read"["path",str"test:a.txt"]))="original"));
    test"transaction rollback"(fun()->
      ignore(call"db.open"["id",str"db";"path",str"test:db.sqlite"]);
      ignore(call"db.script"["id",str"db";"sql",str"CREATE TABLE items(n INTEGER)"]);
      rejects(fun()->call"db.batch"["id",str"db";"commands",arr[
        obj["sql",str"INSERT INTO items VALUES(1)"];obj["sql",str"INSERT INTO missing VALUES(1)"]]]);
      assert(get"rows"(call"db.query"["id",str"db";"sql",str"SELECT COUNT(*) FROM items"])=arr[arr[num 0]]));
    test"database result cap"(fun()->
      rejects(fun()->call"db.query"["id",str"db";"sql",str"SELECT 1 UNION ALL SELECT 2";"max_rows",num 1]));
    test"SQL stays in the opened database"(fun()->
      let outside=Filename.temp_file"ol-headless-outside-" ".sqlite"in
      protect(fun()->
        let other=Sqlite3.db_open outside in
        ignore(Sqlite3.exec other"CREATE TABLE secret(x);INSERT INTO secret VALUES('outside')");
        ignore(Sqlite3.db_close other);
        let created=outside^".new"in
        let script sql=ignore(call"db.script"["id",str"db";"sql",str sql])
        and query sql=ignore(call"db.query"["id",str"db";"sql",str sql])in
        List.iter(fun(run,sql)->rejects(fun()->run sql))[
          script,"ATTACH DATABASE '"^outside^"' AS o";
          script,"attach/**/'"^outside^"'as o";
          query,"ATTACH '"^outside^"' AS o";
          script,"SELECT $a(');ATTACH DATABASE '"^outside^"' AS o;--'";
          script,"SELECT 1;\n--'\nATTACH '"^created^"' AS o;--'";
          script,"ATTACH ':memory:' AS o";
          script,"DETACH main";
          script,"VACUUM";
          query,"VACUUM INTO '"^created^"'";
          script,"PRAGMA max_page_count=1000000";
          query,"PRAGMA journal_mode=OFF";
          query,"SELECT * FROM pragma_database_list";
          query,"SELECT load_extension('"^created^"')"];
        rejects(fun()->query"SELECT * FROM o.secret");
        assert(not(Sys.file_exists created));
        (* words that only look like those statements are ordinary SQL *)
        script"CREATE TABLE notes(attach TEXT, vacuum TEXT DEFAULT 'pragma')";
        script"INSERT INTO notes(attach) VALUES('DETACH; ATTACH x')";
        assert(get"rows"(call"db.query"["id",str"db";"sql",str"SELECT attach, vacuum FROM notes"])
          =arr[arr[str"DETACH; ATTACH x";str"pragma"]]);
        assert(get"rows"(call"db.query"["id",str"db";"sql",str"SELECT name FROM pragma_table_info('notes')"])
          =arr[arr[str"attach"];arr[str"vacuum"]]);
        (* the host's own copy still works, before and after a refusal *)
        ignore(call"db.backup"["id",str"db";"path",str"test:copy.sqlite"]);
        assert(Sys.file_exists(Filename.concat directory"copy.sqlite"));
        rejects(fun()->script"PRAGMA max_page_count=1000000"))
        (fun()->List.iter(fun p->try Sys.remove p with _->())[outside;outside^".new"]));
    test"bounded process output"(fun()->
      let r=call"process.exec"["cwd",str"test:";"command",str"printf hello";"timeout",num 5]in
      assert(get"exit"r=num 0&&get"output"r=str"hello"));
    test"generic JSONL stream"(fun()->
      ignore(call"process.start"["id",str"rpc";"cwd",str"test:";"argv",arr[str"/bin/sh";str"-c";str"printf '{\"value\":7}\\n'"]; "timeout",num 5]);
      let r=call"stream.next"["ids",arr[str"rpc"];"timeout",num 5]in
      assert(get"value"(get"value"r)=num 7);ignore(call"stream.close"["id",str"rpc"]));
    test"argv process preserves literal arguments"(fun()->
      let value="space ' quote $(never-execute)"in
      let r=call"process.run"["cwd",str"test:";"argv",arr[str"/usr/bin/printf";str"%s";str value];"timeout",num 5]in
      assert(get"exit"r=num 0&&get"output"r=str value));
    test"JSON file limit"(fun()->
      ignore(call"file.write"["path",str"test:limit.json";"text",str"{\"value\":12345}"]);
      rejects(fun()->call"json.read"["path",str"test:limit.json";"limit",num 8]));
    test"OS lock releases without deleting the inode"(fun()->
      ignore(call"lock.acquire"["path",str"test:active.lock"]);
      rejects(fun()->call"lock.acquire"["path",str"test:active.lock"]);
      let locked=Filename.concat directory"active.lock"in
      let child ()=match Unix.fork()with
        |0->let fd=Unix.openfile locked[Unix.O_WRONLY]0 in
          (try Unix.lockf fd Unix.F_TLOCK 0;Unix._exit 0 with _->Unix._exit 1)
        |pid->snd(Unix.waitpid[]pid)in
      assert(child()=Unix.WEXITED 1);
      ignore(call"lock.release"["path",str"test:active.lock"]);
      assert(Sys.file_exists locked&&child()=Unix.WEXITED 0));
    test"a lock outlives reading the locked file"(fun()->
      let locked=Filename.concat directory"read.lock"in
      ignore(call"lock.acquire"["path",str"test:read.lock"]);
      ignore(call"file.digest"["path",str"test:read.lock"]);ignore(call"file.read"["path",str"test:read.lock"]);
      let taken=match Unix.fork()with
        |0->let fd=Unix.openfile locked[Unix.O_WRONLY]0 in
          (try Unix.lockf fd Unix.F_TLOCK 0;Unix._exit 0 with _->Unix._exit 1)
        |pid->snd(Unix.waitpid[]pid)=Unix.WEXITED 0 in
      assert(not taken);
      let other=Ports.create["test",directory]in
      rejects(fun()->Ports.perform other"lock.acquire"(obj["path",str"test:read.lock"]));
      ignore(call"lock.release"["path",str"test:read.lock"]);
      ignore(Ports.perform other"lock.acquire"(obj["path",str"test:read.lock"]));Ports.close other);
    test"a command sees only the environment it was given"(fun()->
      let secret="only-the-host-knows"in
      Unix.putenv"OL_CHECK_SECRET"secret;Unix.putenv"OL_CHECK_NAMED""named";
      let run command=text(get"output"(call"process.exec"["cwd",str"test:";"command",str command;"timeout",num 5]))in
      protect(fun()->
        assert(run"echo \"[$OL_CHECK_SECRET][$OL_CHECK_NAMED]\""="[][]\n");
        assert(run"test -n \"$PATH\" && echo path"="path\n");
        assert(call"environment"["names",arr[str"OL_CHECK_SECRET"]]=obj["OL_CHECK_SECRET",str""]);
        Unix.putenv"OL_HOST_ENV_ALLOW""OTHER, OL_CHECK_NAMED";
        assert(run"echo \"[$OL_CHECK_SECRET][$OL_CHECK_NAMED]\""="[][named]\n");
        assert(call"environment"["names",arr[str"OL_CHECK_NAMED"]]=obj["OL_CHECK_NAMED",str"named"]);
        Unix.putenv"OL_HOST_ENV_INHERIT""1";
        assert(run"echo \"[$OL_CHECK_SECRET]\""="["^secret^"]\n"))
        (fun()->List.iter(fun name->Unix.putenv name"")["OL_CHECK_SECRET";"OL_CHECK_NAMED";"OL_HOST_ENV_ALLOW";"OL_HOST_ENV_INHERIT"]));
    (* new code only *)
    if Unix.geteuid()<>0 && Sys.file_exists"/proc/self/environ" then
      test"nor can it read the host's own"(fun()->
        let read()=call"process.exec"["cwd",str"test:";"command",str(Printf.sprintf"cat /proc/%d/environ >/dev/null"(Unix.getpid()));"timeout",num 5]in
        assert(get"exit"(read())=num 0);
        match Unix.fork()with
        | 0->(try Process.hide_process();Unix._exit(if get"exit"(read())=num 0 then 1 else 0)with _->Unix._exit 2)
        | pid->assert(snd(Unix.waitpid[]pid)=Unix.WEXITED 0));
    (* end *)
    test"fragmented LSP frame"(fun()->
      let st=Ports.fresh_stream"lsp"in
      List.iter(Ports.feed st)["Content-Len";"gth: 7\r\n\r";"\n{\"n\":";"1}"];
      assert(Queue.take st.frames="{\"n\":1}"&&Buffer.length st.buffer=0));
    test"ambiguous LSP content length rejected"(fun()->
      let st=Ports.fresh_stream"lsp"in
      rejects(fun()->Ports.feed st"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}";
        if Queue.is_empty st.frames&&st.ended then failwith"broken"));
    test"a busy stream loses no line and disturbs no other operation"(fun()->
      (* 1000 lines while nothing reads them: more than the 128 that are kept *)
      ignore(call"process.start"["id",str"busy";"cwd",str"test:";"framing",str"text";
        "argv",arr[str"/bin/sh";str"-c";str"i=0; while [ $i -lt 1000 ]; do echo line$i; i=$((i+1)); done"];"timeout",num 20]);
      protect(fun()->
        Unix.sleepf 0.3;
        let r=call"process.exec"["cwd",str"test:";"command",str"sleep 0.3; printf ok";"timeout",num 5]in
        assert(get"output"r=str"ok");
        for i=0 to 999 do
          let r=call"stream.next"["ids",arr[str"busy"];"timeout",num 10]in
          assert(get"value"r=str(Printf.sprintf"line%d"i))
        done)(fun()->ignore(call"stream.close"["id",str"busy"])));
    test"a frame past its limit breaks its own stream only"(fun()->
      ignore(call"process.start"["id",str"wide";"cwd",str"test:";"framing",str"text";
        "argv",arr[str"/bin/sh";str"-c";str"head -c 2000000 /dev/zero | tr '\\000' x; sleep 5"];"timeout",num 20]);
      ignore(call"process.start"["id",str"other";"cwd",str"test:";"framing",str"text";
        "argv",arr[str"/bin/sh";str"-c";str"sleep 0.7; echo hello"];"timeout",num 20]);
      protect(fun()->
        assert(get"value"(call"stream.next"["ids",arr[str"other"];"timeout",num 5])=str"hello");
        rejects(fun()->call"stream.next"["ids",arr[str"wide"];"timeout",num 5]))
        (fun()->List.iter(fun id->ignore(call"stream.close"["id",str id]))["wide";"other"]));
    test"a full stream is still finished, or refused, as a whole"(fun()->
      let finish lines=
        ignore(call"process.start"["id",str"end";"cwd",str"test:";"framing",str"text";
          "argv",arr[str"/bin/sh";str"-c";str(Printf.sprintf"cat >/dev/null; i=0; while [ $i -lt %d ]; do echo $i; i=$((i+1)); done"lines)];"timeout",num 20]);
        protect(fun()->call"stream.finish"["id",str"end"])(fun()->ignore(call"stream.close"["id",str"end"]))in
      assert(List.length(list(get"remaining"(finish 100)))=100);
      rejects(fun()->finish 1000));
    (let log=Filename.concat directory"request"in
     let pid,port=web_server log and forbidden,other=web_server(Filename.concat directory"forbidden")in
     let asked()=List.length(List.filter(String.starts_with ~prefix:"request.")(Array.to_list(Sys.readdir directory)))in
     let last()=read_file(log^"."^string_of_int(asked()))in
     let at port path=Printf.sprintf"http://127.0.0.1:%d%s"port path in
     let request ?(more=[])url=call"http.request"(["url",str url;"timeout",num 5]@more)in
     let started id url=
       protect(fun()->ignore(call"http.start"["id",str id;"url",str url;"body",str"x";"timeout",num 5]);
         call"stream.next"["ids",arr[str id];"timeout",num 5])(fun()->ignore(call"stream.close"["id",str id]))in
     let contains part text=match Str.search_forward(Str.regexp_string part)text 0 with _->true|exception Not_found->false in
     protect(fun()->
       test"HTTP refuses this machine, however it is written"(fun()->
         let p=string_of_int port in
         List.iter(fun url->
           rejects(fun()->request url);rejects(fun()->started"s"url);
           if asked()<>0 then failwith("reached by "^url))[
           at port"/";"http://localhost:"^p^"/";"http://LOCALHOST.:"^p^"/";"http://a.localhost:"^p^"/";
           "http://2130706433:"^p^"/";"http://0x7f000001:"^p^"/";"http://0x7f.1:"^p^"/";"http://127.1:"^p^"/";"http://0177.0.0.1:"^p^"/";
           "http://127.0.0.1.:"^p^"/";"http://127%2e0%2e0%2e1:"^p^"/";
           "http://[::1]:"^p^"/";"http://[::ffff:127.0.0.1]:"^p^"/";"http://[::ffff:7f00:1]:"^p^"/";"http://[::127.0.0.1]:"^p^"/";
           "http://127.0.0.1:"^p^"?:80/";"http://127.0.0.1:"^p^"#:80/";"http://127.0.0.1:"^p^"\\:80/";
           "http://example.com@127.0.0.1:"^p^"/";"http://127.0.0.1:"^p^"\\@example.com/";
           "http://no-such-host.invalid:"^p^"/"]);
       test"curl reads no configuration of the user's"(fun()->
         let home=env"HOME"""in
         write_file(Filename.concat directory".curlrc")("url = \""^at port"/from-curlrc"^"\"\n");
         Unix.putenv"HOME"directory;
         protect(fun()->Unix.putenv"OL_HEADLESS_ALLOW_PRIVATE_NET""1";
           let before=asked()in
           assert(get"body"(request(at port"/plain"))=str"body of /plain");assert(asked()=before+1))
           (fun()->Unix.putenv"HOME"home;Unix.putenv"OL_HEADLESS_ALLOW_PRIVATE_NET"""));
       (* new code only *)
       test"HTTP reaches an endpoint the operator listed, and only that"(fun()->
         Unix.putenv"OL_HEADLESS_ALLOW_INTERNAL"(Printf.sprintf"127.0.0.1:%d, pinned.test:%d"port port);
         assert(get"body"(request(at port"/listed?q=1"))=str"body of /listed?q=1");
         assert(get"value"(started"s"(at port"/streamed"))=str"body of /streamed");
         assert(contains"POST /streamed "(last()));
         rejects(fun()->request(at other"/")));
       test"HTTP connects to the address that was checked"(fun()->
         let real= !Http.resolve and lookups=ref 0 in
         Http.resolve:=(fun host->assert(host="pinned.test");incr lookups;["127.0.0.1"]);
         protect(fun()->
           assert(get"body"(request(Printf.sprintf"http://Pinned.Test.:%d/x"port))=str"body of /x");
           assert(!lookups=1&&contains(Printf.sprintf"Host: pinned.test:%d\r\n"port)(last())))
           (fun()->Http.resolve:=real));
       test"HTTP follows redirects one checked hop at a time"(fun()->
         let real= !Http.resolve in Http.resolve:=(fun _->["127.0.0.1"]);
         let headers=["Authorization","secret-token";"X-Api-Key","secret-key";"Accept","text/x"]in
         let follow ?body path=request(at port path)~more:(["redirects",bool true;
           "headers",arr(List.map(fun(k,v)->arr[str k;str v])headers)]@match body with None->[]|Some b->["body",str b])in
         protect(fun()->
           assert(get"body"(follow"/to=302=/second")=str"body of /second");
           assert(contains"secret-token"(last())&&contains"secret-key"(last()));
           assert(get"body"(follow(Printf.sprintf"/to=307=http://pinned.test:%d/other"port)~body:"payload")=str"body of /other");
           assert(contains"POST /other"(last())&&contains"payload"(last())&&contains"text/x"(last())&&not(contains"secret-"(last())));
           assert(get"body"(follow"/to=303=/see"~body:"payload")=str"body of /see");
           assert(contains"GET /see"(last())&&not(contains"payload"(last())));
           let before=asked()in rejects(fun()->follow"/loop");assert(asked()=before+6);
           List.iter(fun target->rejects(fun()->follow("/to=302="^target)))
             [at other"/hidden";"file:///etc/passwd";"http://[::1]:"^string_of_int other^"/";"http://localhost:"^string_of_int other^"/"];
           assert(not(Sys.file_exists(Filename.concat directory"forbidden.1")));
           rejects(fun()->request(at port"/to=302=/second")))
           (fun()->Http.resolve:=real;Unix.putenv"OL_HEADLESS_ALLOW_INTERNAL"""));
       test"which addresses are public"(fun()->
         let real= !Http.resolve in
         protect(fun()->
           let through address=Http.resolve:=(fun _->["93.184.216.34";address]);
             match Http.guard(Http.parse"https://name.test/")with
             | lines->List.mem("resolve = \"name.test:443:93.184.216.34,"^(if String.contains address ':'then"["^address^"]"else address)^"\"")lines
             | exception Invalid_argument _->false in
           List.iter(fun a->if not(through a)then failwith a)["1.1.1.1";"172.32.0.1";"100.128.0.1";"192.0.1.1";"2606:4700::1111";"64:ff9b::101:101"];
           List.iter(fun a->if through a then failwith a)["0.0.0.0";"10.1.2.3";"100.64.0.1";"127.0.0.2";"169.254.169.254";"172.16.0.1";
             "192.168.1.1";"192.0.0.8";"192.0.2.1";"198.18.0.1";"198.51.100.1";"203.0.113.1";"168.63.129.16";"224.0.0.1";"255.255.255.255";
             "::";"::1";"::ffff:127.0.0.1";"::7f00:1";"fc00::1";"fd00::1";"fe80::1";"fec0::1";"ff02::1";
             "64:ff9b::7f00:1";"64:ff9b::a9fe:a9fe";"64:ff9b:1::1";"2002:7f00:1::";"2001::1";"2001:db8::1"];
           Http.resolve:=(fun _->[]);rejects(fun()->Http.guard(Http.parse"https://name.test/"));
           Http.resolve:=(fun _->raise Not_found);rejects(fun()->Http.guard(Http.parse"https://name.test/")))
           (fun()->Http.resolve:=real))
       (* end *)
       )(fun()->List.iter(fun p->Unix.kill p Sys.sigkill;ignore(Unix.waitpid[]p))[pid;forbidden]));
    (let alive pid=try ignore(input_line(open_in("/proc/"^string_of_int pid^"/stat")));
         (* a process that only waits to be collected is not running *)
         let stat=read_file("/proc/"^string_of_int pid^"/stat")in stat.[String.rindex stat ')'+2]<>'Z'
       with Sys_error _|End_of_file->false in
     let gone pid=let until=Unix.gettimeofday()+.2. in
       while alive pid&&Unix.gettimeofday()<until do Unix.sleepf 0.02 done;not(alive pid)in
     let left=read_file and mark=Filename.concat directory"left"in
     let background="sleep 60 >/dev/null 2>&1 </dev/null & echo $! > left; "in
     let pid()=let p=int_of_string(String.trim(left mark))in Sys.remove mark;p in
     test"a finished command leaves nothing running"(fun()->
       let r=call"process.exec"["cwd",str"test:";"command",str(background^"echo done; exit 3");"timeout",num 5]in
       assert(get"output"r=str"done\n"&&get"exit"r=num 3&&get"timeout"r=bool false);assert(gone(pid())));
     test"nor does a background job, a stream, or one that ran out of time"(fun()->
       let job=call"process.exec"["cwd",str"test:";"command",str background;"timeout",num 5;"background",bool true]in
       let rec collect tries=let r=call"process.collect"["id",get"job"job]in
         if get"status"r=str"done"||tries=0 then r else(Unix.sleepf 0.05;collect(tries-1))in
       let r=collect 100 in
       assert(get"status"r=str"done"&&get"exit"r=num 0);assert(gone(pid()));
       ignore(call"process.start"["id",str"left";"cwd",str"test:";"argv",arr[str"/bin/sh";str"-c";str background];"timeout",num 5]);
       ignore(call"stream.finish"["id",str"left"]);assert(gone(pid()));
       (* its output is still held: the command is not done until the time is up *)
       let r=call"process.exec"["cwd",str"test:";"command",str"sleep 60 & echo $! > left";"timeout",num 1]in
       assert(get"timeout"r=bool true);assert(gone(pid()))));
    test"listening leaves an existing file alone"(fun()->
      let kept=Filename.concat directory"kept"in write_file kept"kept";
      rejects(fun()->try call"socket.listen"["id",str"sock";"path",str"test:kept"]with Unix.Unix_error _->failwith"in use");
      assert(read_file kept="kept"));
    test"a listening socket's file goes with its stream"(fun()->
      let file=Filename.concat directory"s.sock"in
      ignore(call"socket.listen"["id",str"sock";"path",str"test:s.sock"]);assert(Sys.file_exists file);
      ignore(call"stream.close"["id",str"sock"]);assert(not(Sys.file_exists file)));
    test"bundle parts stay beside their bundle"(fun()->
      let bundles=Filename.concat directory"bundles"in
      List.iter(fun d->Unix.mkdir d 0o700)[bundles;bundles^"/app.parts";bundles^"/app.parts/folder"];
      write_file(bundles^"/app.parts/a.wasm")"part";write_file(Filename.concat directory"beside.wasm")"other";
      Unix.symlink directory(bundles^"/away");Unix.symlink"../../beside.wasm"(bundles^"/app.parts/link.wasm");
      assert(read_file(Machine.safe_part_path bundles"app.parts/a.wasm")="part");
      List.iter(fun part->rejects(fun()->Machine.safe_part_path bundles part))
        ["";".";"..";"/";"app.parts";"app.parts/";"app.parts/folder";"app.parts/missing.wasm";"../beside.wasm";"app.parts/../../beside.wasm";
         "app.parts//a.wasm";"./app.parts/a.wasm";"away/beside.wasm";"app.parts/link.wasm";"/etc/passwd";"app.parts\\a.wasm";"app.parts/a.wasm\000"]);
    test"stream close is idempotent"(fun()->ignore(call"stream.close"["id",str"closed"]));
    test"owned temporary cleanup"(fun()->
      let r=call"temp.directory"["root",str"test"]in
      let p=text(get"path"r)in ignore(call"file.write"["path",str(p^"/owned");"text",str"x"]);
      ignore(call"temp.remove"["path",str p]);assert(not(Sys.file_exists(text(get"native"r)))));
    if !failed=0 then Printf.printf"headless: %d generic port checks passed\n%!" !count)
    (fun()->Ports.close ports;Ports.remove_owned directory);
  if !failed>0 then(Printf.printf"headless: %d of %d checks FAILED\n%!" !failed !count;exit 1)

