      *> cobc: -fstatic-call
      *================================================================
      * POT - an HTCPCP (RFC 2324) coffee pot for the HTTP Arena
      * December Hackathon. Plain fixed-format COBOL, no ALLOCATE,
      * no ADDRESS OF, no intrinsic functions. It is written for
      * gcobol: text is read as numbers, one byte at a time or four
      * and eight at a time, because gcobol compiles a comparison of
      * numbers to machine code and one of characters to a call.
      *
      * The system calls are CALLs of C library functions (static
      * calls): socket, setsockopt, bind, listen, epoll_create1,
      * epoll_ctl, epoll_wait, accept4, recv, send, close, shutdown,
      * fork, sched_getaffinity, syscall (io_uring) and strtol. One
      * process per CPU in the affinity mask, each with its own
      * SO_REUSEPORT listener. Each process waits with io_uring where
      * the kernel allows it, and with epoll where it doesn't.
      *================================================================
       IDENTIFICATION DIVISION.
       PROGRAM-ID. POT.
       DATA DIVISION.
       WORKING-STORAGE SECTION.
      *---------------------------------------------------------------
      * C constants, passed BY VALUE
      *---------------------------------------------------------------
       01 K-ZERO              BINARY-LONG VALUE 0.
       01 K-AF-INET           BINARY-LONG VALUE 2.
      * SOCK_STREAM (1) + SOCK_NONBLOCK (2048)
       01 K-SOCK-STREAM-NB    BINARY-LONG VALUE 2049.
       01 K-SOL-SOCKET        BINARY-LONG VALUE 1.
       01 K-SO-REUSEADDR      BINARY-LONG VALUE 2.
       01 K-SO-REUSEPORT      BINARY-LONG VALUE 15.
       01 K-IPPROTO-TCP       BINARY-LONG VALUE 6.
       01 K-TCP-NODELAY       BINARY-LONG VALUE 1.
       01 K-OPTLEN            BINARY-LONG VALUE 4.
       01 K-ADDRLEN           BINARY-LONG VALUE 16.
       01 K-BACKLOG           BINARY-LONG VALUE 65535.
       01 K-EPOLL-ADD         BINARY-LONG VALUE 1.
       01 K-MAXEV             BINARY-LONG VALUE 512.
       01 K-FOREVER           BINARY-LONG VALUE -1.
       01 K-NONBLOCK          BINARY-LONG VALUE 2048.
       01 K-NOSIGNAL          BINARY-LONG VALUE 16384.
       01 K-MASK-SIZE         BINARY-LONG VALUE 128.
       01 K-MAXFD             BINARY-LONG VALUE 8192.
       01 K-WB-SIZE           BINARY-LONG VALUE 16383.
       01 K-HOLD-SIZE         BINARY-LONG VALUE 1024.
       01 K-OB-FLUSH          BINARY-LONG VALUE 60000.
       01 INT-ONE             BINARY-LONG VALUE 1.
      * struct sockaddr_in for 0.0.0.0:8080 (family 2, port 0x1F90)
       01 LISTEN-ADDR         PIC X(16)
                              VALUE X"02001F90000000000000000000000000".
      * struct epoll_event, packed on x86-64: events, then 64-bit data
       01 EV-IN.
          05 EVI-MASK         BINARY-LONG UNSIGNED VALUE 1.
          05 EVI-FD            BINARY-LONG VALUE 0.
          05 EVI-PAD          BINARY-LONG VALUE 0.
       01 EVENTS.
          05 EV OCCURS 512.
             10 EV-MASK       BINARY-LONG UNSIGNED.
             10 EV-FD          BINARY-LONG.
             10 EV-PAD        BINARY-LONG.
      *---------------------------------------------------------------
      * Which worker gets a new connection: a classic BPF program on
      * the SO_REUSEPORT group returns the number of the CPU that the
      * connection came in on, modulo the number of workers. A worker
      * then talks to the few clients on the same CPUs, not to all of
      * them, and one wake-up of a client delivers several answers.
      * A number with no listener falls back to the kernel's hash.
      *---------------------------------------------------------------
       01 K-ATTACH-CBPF       BINARY-LONG VALUE 51.
       01 K-FPROG-LEN         BINARY-LONG VALUE 16.
      * struct sock_filter: 16-bit code, two 8-bit jumps, 32-bit k
       01 STEER-CODE.
      *    load the CPU's number: SKF_AD_OFF + SKF_AD_CPU
          05 FILLER           PIC X(8) VALUE X"2000000024F0FFFF".
      *    modulo the number of workers
          05 FILLER           PIC X(4) VALUE X"94000000".
          05 STEER-MOD        BINARY-LONG.
      *    return it
          05 FILLER           PIC X(8) VALUE X"1600000000000000".
      * struct sock_fprog
       01 STEER-PROG.
          05 STEER-LEN        BINARY-DOUBLE VALUE 3.
          05 STEER-ADDR       BINARY-DOUBLE.
       01 CPU-MASK.
          05 CPU-BYTE         BINARY-CHAR UNSIGNED OCCURS 128.
      *---------------------------------------------------------------
      * io_uring. Each CALL costs a gcobol program a copy of its
      * runtime's state, more than parsing a request does. With
      * io_uring one CALL submits every answer and collects every
      * request that has come in since the last one.
      * The rings live in page-aligned pages of RING-AREA, handed to
      * the kernel (IORING_SETUP_NO_MMAP), so the program reads and
      * writes them as its own storage, with no pointers. The ring is
      * set up with DEFER_TASKRUN, so the kernel writes completions
      * and received bytes only inside io_uring_enter.
      *---------------------------------------------------------------
       01 K-SYS-SETUP         BINARY-DOUBLE VALUE 425.
       01 K-SYS-ENTER         BINARY-DOUBLE VALUE 426.
       01 K-SYS-REGISTER      BINARY-DOUBLE VALUE 427.
       01 K-D0                BINARY-DOUBLE VALUE 0.
       01 K-D1                BINARY-DOUBLE VALUE 1.
       01 K-PBUF-RING         BINARY-DOUBLE VALUE 22.
       01 K-RING-QD           BINARY-DOUBLE VALUE 64.
       01 K-TEN               BINARY-LONG VALUE 10.
       01 K-SHUT-RDWR         BINARY-LONG VALUE 2.
       01 K-SOCK-STREAM       BINARY-LONG VALUE 1.
      * CQSIZE + SINGLE_ISSUER + DEFER_TASKRUN + NO_MMAP
       01 K-SETUP-FLAGS       BINARY-LONG VALUE 28680.
       01 K-SQ-N              BINARY-LONG VALUE 64.
       01 K-CQ-N              BINARY-LONG VALUE 128.
       01 K-NBUF              BINARY-LONG VALUE 256.
       01 K-BUF-SIZE          BINARY-LONG VALUE 4096.
       01 K-ENOBUFS           BINARY-LONG VALUE -105.
      * a submission's first four bytes: opcode, flags, priority
      * accept 13, multishot 1
       01 K-SQE-ACCEPT        BINARY-LONG VALUE 65549.
      * receive 27, IOSQE_BUFFER_SELECT 32, multishot 2
       01 K-SQE-RECV          BINARY-LONG VALUE 139291.
      * send 26 and close 19, IOSQE_CQE_SKIP_SUCCESS 64: only one
      * that fails completes
       01 K-SQE-SEND          BINARY-LONG VALUE 16410.
       01 K-SQE-CLOSE         BINARY-LONG VALUE 16403.
      * MSG_NOSIGNAL + MSG_WAITALL + MSG_DONTWAIT: a send that can't
      * take the whole answer fails, so OB is free after the CALL
       01 K-SEND-FLAGS        BINARY-LONG VALUE 16704.
      * a page to align, then one each for the rings, the submission
      * entries and the buffer ring, then 256 buffers of 4096
       01 RING-AREA           PIC X(1064960).
       01 RING-BYTES REDEFINES RING-AREA.
          05 RING-PAGE        PIC X(4096) OCCURS 260.
       01 RING-SHORTS REDEFINES RING-AREA.
          05 RS2              BINARY-SHORT UNSIGNED OCCURS 532480.
       01 RING-LONGS REDEFINES RING-AREA.
          05 RL               BINARY-LONG OCCURS 266240.
       01 RING-DOUBLES REDEFINES RING-AREA.
          05 RD               BINARY-DOUBLE OCCURS 133120.
       01 URING               BINARY-LONG VALUE 0.
       01 UFD                 BINARY-LONG.
       01 U-FD                BINARY-DOUBLE.
       01 U-SUB               BINARY-DOUBLE.
       01 NPEND               BINARY-LONG VALUE 0.
       01 AREA-ADDR           BINARY-DOUBLE.
       01 AREA-ADDR-B REDEFINES AREA-ADDR.
          05 AA-LOW           BINARY-SHORT UNSIGNED.
          05 FILLER           PIC X(6).
       01 OB-ADDR             BINARY-DOUBLE.
       01 RING-BASE           BINARY-DOUBLE.
      * RING-AREA bytes before the first page, then as BINARY-LONGs
       01 ALN                 BINARY-LONG.
       01 BASE-L              BINARY-LONG.
      * where things are, as subscripts of RL, RD or RS2
       01 I-SQ-TAIL           BINARY-LONG.
       01 I-CQ-HEAD           BINARY-LONG.
       01 I-CQ-TAIL           BINARY-LONG.
       01 I-CQES              BINARY-LONG.
       01 I-SQES              BINARY-LONG.
       01 I-BRING             BINARY-LONG.
       01 I-BTAIL             BINARY-LONG.
      * the next submission slot, completion and buffer ring slot
       01 SQ-IDX              BINARY-LONG VALUE 0.
       01 SQ-TAIL             BINARY-LONG VALUE 0.
       01 SX                  BINARY-LONG.
       01 CQ-IDX              BINARY-LONG VALUE 0.
       01 CQ-HEAD             BINARY-LONG VALUE 0.
       01 CQ-END              BINARY-LONG VALUE 0.
       01 QX                  BINARY-LONG.
       01 BT-IDX              BINARY-LONG VALUE 0.
       01 BT-TAIL             BINARY-LONG VALUE 0.
       01 BX                  BINARY-LONG.
       01 BID                 BINARY-LONG.
       01 BUF-P               BINARY-LONG.
       01 UI                  BINARY-LONG.
      * one completion: what it was about, its result and its flags
       01 CQE-KIND            BINARY-LONG.
          88 CQE-ACCEPT       VALUE 0.
          88 CQE-RECV         VALUE 1.
          88 CQE-SEND         VALUE 2.
       01 CQE-RES             BINARY-LONG.
       01 CQE-BITS            BINARY-LONG.
       01 CQE-MORE            BINARY-LONG.
       01 CQE-HASBUF          BINARY-LONG.
      * where in OB the answers to this connection start
       01 OSTART              BINARY-LONG VALUE 1.
      * struct io_uring_params
       01 RPARAMS.
          05 RP-SQ-ENTRIES    BINARY-LONG UNSIGNED.
          05 RP-CQ-ENTRIES    BINARY-LONG UNSIGNED.
          05 RP-FLAGS         BINARY-LONG UNSIGNED.
          05 RP-SQ-CPU        BINARY-LONG UNSIGNED.
          05 RP-SQ-IDLE       BINARY-LONG UNSIGNED.
          05 RP-FEATURES      BINARY-LONG UNSIGNED.
          05 RP-WQ-FD         BINARY-LONG UNSIGNED.
          05 FILLER           PIC X(12).
          05 SQO-HEAD         BINARY-LONG UNSIGNED.
          05 SQO-TAIL         BINARY-LONG UNSIGNED.
          05 SQO-MASK         BINARY-LONG UNSIGNED.
          05 SQO-ENTRIES      BINARY-LONG UNSIGNED.
          05 SQO-FLAGS        BINARY-LONG UNSIGNED.
          05 SQO-DROPPED      BINARY-LONG UNSIGNED.
          05 SQO-ARRAY        BINARY-LONG UNSIGNED.
          05 FILLER           PIC X(4).
          05 SQO-UADDR        BINARY-DOUBLE.
          05 CQO-HEAD         BINARY-LONG UNSIGNED.
          05 CQO-TAIL         BINARY-LONG UNSIGNED.
          05 CQO-MASK         BINARY-LONG UNSIGNED.
          05 CQO-ENTRIES      BINARY-LONG UNSIGNED.
          05 CQO-OVERFLOW     BINARY-LONG UNSIGNED.
          05 CQO-CQES         BINARY-LONG UNSIGNED.
          05 FILLER           PIC X(8).
          05 CQO-UADDR        BINARY-DOUBLE.
      * struct io_uring_buf_reg
       01 BREG.
          05 BREG-ADDR        BINARY-DOUBLE.
          05 BREG-ENTRIES     BINARY-LONG UNSIGNED.
          05 FILLER           PIC X(28).
       01 BUF-TAB.
          05 BUF-ADDR         BINARY-DOUBLE OCCURS 256.
          05 BUF-OFF          BINARY-LONG OCCURS 256.
      * 0 closed, 1 open, 2 shut down and waiting for its last
      * completion
       01 CONN-STATES.
          05 C-STATE          BINARY-LONG OCCURS 8192.
      *---------------------------------------------------------------
      * process and loop state
      *---------------------------------------------------------------
       01 RC                  BINARY-LONG.
       01 LFD                 BINARY-LONG.
       01 EPFD                BINARY-LONG.
       01 SFD                  BINARY-LONG.
       01 NFD                 BINARY-LONG.
       01 CX                  BINARY-LONG.
       01 NEV                 BINARY-LONG.
       01 EI                  BINARY-LONG.
       01 NCPU                BINARY-LONG.
       01 WI                  BINARY-LONG.
       01 MI                  BINARY-LONG.
       01 MV                  BINARY-LONG.
       01 MR                  BINARY-LONG.
       01 CHILD-FLAG          PIC X VALUE "N".
          88 IS-CHILD         VALUE "Y".
      *---------------------------------------------------------------
      * connections: what is left of a request that is still coming
      *---------------------------------------------------------------
       01 CONN-LENS.
          05 C-LEN            BINARY-LONG OCCURS 8192.
       01 CONN-BUFS.
          05 C-BUF            PIC X(1024) OCCURS 8192.
      *---------------------------------------------------------------
      * buffers: what came in, what goes out, one answer's body
      *---------------------------------------------------------------
       01 WB                  PIC X(16400).
       01 WB-BYTES REDEFINES WB.
          05 WN               BINARY-CHAR UNSIGNED OCCURS 16400.
       01 WLEN                BINARY-LONG.
       01 WPOS                BINARY-LONG.
       01 AVAIL               BINARY-LONG.
       01 NREAD               BINARY-LONG.
       01 OB                  PIC X(65536).
       01 OB-BYTES REDEFINES OB.
          05 OBN              BINARY-CHAR UNSIGNED OCCURS 65536.
       01 OLEN                BINARY-LONG.
       01 OPOS                BINARY-LONG.
       01 SPOS                BINARY-LONG.
       01 SLEFT               BINARY-LONG.
       01 NSENT               BINARY-LONG.
       01 BLEN                BINARY-LONG.
      * bytes of an earlier read this one is added to
       01 HELD                BINARY-LONG.
      *---------------------------------------------------------------
      * the parse of one request
      *---------------------------------------------------------------
       01 RS                  BINARY-LONG.
       01 REM                 BINARY-LONG.
       01 Q                   BINARY-LONG.
       01 H                   BINARY-LONG.
       01 E                   BINARY-LONG.
       01 LE                  BINARY-LONG.
       01 LL                  BINARY-LONG.
       01 T1                  BINARY-LONG.
       01 T2                  BINARY-LONG.
       01 PP                  BINARY-LONG.
       01 BS                  BINARY-LONG.
       01 CL                  BINARY-LONG.
       01 AA-S                BINARY-LONG.
       01 AA-E                BINARY-LONG.
       01 P                   BINARY-LONG.
       01 NS                  BINARY-LONG.
       01 NL                  BINARY-LONG.
       01 QV                  BINARY-LONG.
       01 QD                  BINARY-LONG.
       01 QW                  BINARY-LONG.
       01 SI                  BINARY-LONG.
       01 SL                  BINARY-LONG.
       01 DGT                 BINARY-LONG.
       01 B1                  BINARY-LONG.
       01 HX                  BINARY-LONG.
      * 0 not read yet or not a pot, 1 a pot, 2 the teapot
       01 POT-KIND            BINARY-LONG.
      * 1 teapot, 2 menu, 3 stopped, 4 black, 5 additions, 6 bad
       01 BODY-KIND           BINARY-LONG.
      * 0 or 1
       01 ALCOHOL             BINARY-LONG.
       01 ASKS-CLOSE          BINARY-LONG.
       01 CLOSING             BINARY-LONG.
       01 SEND-FAILED         BINARY-LONG.
      * four, eight and sixteen bytes of text as binary numbers
       01 X4                  PIC X(4).
       01 N4 REDEFINES X4     BINARY-LONG.
       01 X8                  PIC X(8).
       01 N8 REDEFINES X8     BINARY-DOUBLE.
       01 X16                 PIC X(16).
       01 X16-NUMBERS REDEFINES X16.
          05 N16-1            BINARY-DOUBLE.
          05 N16-2            BINARY-DOUBLE.
       01 HN                  PIC X(17).
       01 BYTE-GRP.
          05 BYTE-X           PIC X.
       01 BYTE-N REDEFINES BYTE-GRP BINARY-CHAR UNSIGNED.
      *---------------------------------------------------------------
      * the additions a request asks for
      *---------------------------------------------------------------
       01 NI                  BINARY-LONG.
       01 II                  BINARY-LONG.
       01 JJ                  BINARY-LONG.
       01 J1                  BINARY-LONG.
       01 KM                  BINARY-LONG.
       01 ITEMS.
          05 ITEM OCCURS 64.
             10 IT-M          BINARY-LONG.
             10 IT-Q          BINARY-LONG.
      *---------------------------------------------------------------
      * RFC 2324: the menu (2.2.2.1) and the coffee schemes (3)
      *---------------------------------------------------------------
       01 MENU-DATA.
          05 FILLER PIC X(13) VALUE "Cream".
          05 FILLER PIC X(13) VALUE "Half-and-half".
          05 FILLER PIC X(13) VALUE "Whole-milk".
          05 FILLER PIC X(13) VALUE "Part-Skim".
          05 FILLER PIC X(13) VALUE "Skim".
          05 FILLER PIC X(13) VALUE "Non-Dairy".
          05 FILLER PIC X(13) VALUE "Vanilla".
          05 FILLER PIC X(13) VALUE "Almond".
          05 FILLER PIC X(13) VALUE "Raspberry".
          05 FILLER PIC X(13) VALUE "Chocolate".
          05 FILLER PIC X(13) VALUE "Whisky".
          05 FILLER PIC X(13) VALUE "Rum".
          05 FILLER PIC X(13) VALUE "Kahlua".
          05 FILLER PIC X(13) VALUE "Aquavit".
       01 MENU-TAB REDEFINES MENU-DATA.
          05 MENU-NAME        PIC X(13) OCCURS 14.
       01 MENU-LENS.
          05 MENU-LEN         BINARY-LONG OCCURS 14.
      * a name with the ", " after it, and the length of both
       01 MENU-OUTS.
          05 MENU-OUT         PIC X(16) OCCURS 14.
       01 MENU-OLENS.
          05 MENU-OLEN        BINARY-LONG OCCURS 14.
      * the first and last eight bytes of a name, or four, as numbers
       01 MENU-ENDS.
          05 MENU-END OCCURS 14.
             10 MENU-HEAD8    BINARY-DOUBLE.
             10 MENU-TAIL8    BINARY-DOUBLE.
             10 MENU-HEAD4    BINARY-LONG.
             10 MENU-TAIL4    BINARY-LONG.
      * by 7 times a name's length plus its first byte: no two names
      * on the menu share a place
       01 MENU-PLACES.
          05 MENU-AT          BINARY-LONG OCCURS 400.
      * the first menu entry that is alcohol
       01 K-ALC-FIRST         BINARY-LONG VALUE 11.
       01 MENU-BODY           PIC X(256).
       01 MENU-BLEN           BINARY-LONG.
       01 SCH-DATA.
          05 FILLER PIC X(36) VALUE "koffie".
          05 FILLER PIC X(36) VALUE "q%C3%A6hv%C3%A6".
          05 FILLER PIC X(36) VALUE "%D9%82%D9%87%D9%88%D8%A9".
          05 FILLER PIC X(36) VALUE "akeita".
          05 FILLER PIC X(36) VALUE "koffee".
          05 FILLER PIC X(36) VALUE "kahva".
          05 FILLER PIC X(36) VALUE "kafe".
          05 FILLER PIC X(36) VALUE "caf%C3%E8".
          05 FILLER PIC X(36) VALUE "%E5%92%96%E5%95%A1".
          05 FILLER PIC X(36) VALUE "kava".
          05 FILLER PIC X(36) VALUE "k%C3%A1va".
          05 FILLER PIC X(36) VALUE "kaffe".
          05 FILLER PIC X(36) VALUE "coffee".
          05 FILLER PIC X(36) VALUE "kafo".
          05 FILLER PIC X(36) VALUE "kohv".
          05 FILLER PIC X(36) VALUE "kahvi".
          05 FILLER PIC X(36) VALUE "%4Baffee".
          05 FILLER PIC X(36) VALUE
             "%CE%BA%CE%B1%CF%86%CE%AD".
          05 FILLER PIC X(36) VALUE
             "%E0%A4%95%E0%A5%8C%E0%A4%AB%E0%A5%80".
          05 FILLER PIC X(36) VALUE
             "%E3%82%B3%E3%83%BC%E3%83%92%E3%83%BC".
          05 FILLER PIC X(36) VALUE
             "%EC%BB%A4%ED%94%BC".
          05 FILLER PIC X(36) VALUE
             "%D0%BA%D0%BE%D1%84%D0%B5".
          05 FILLER PIC X(36) VALUE
             "%E0%B8%81%E0%B8%B2%E0%B9%81%E0%B8%9F".
       01 SCH-TAB REDEFINES SCH-DATA.
          05 SCH-NAME OCCURS 23.
             10 SCH-BYTE      BINARY-CHAR UNSIGNED OCCURS 36.
       01 SCH-LENS.
          05 SCH-LEN          BINARY-LONG OCCURS 23.
       01 K-NSCH              BINARY-LONG VALUE 23.
      * the texts the parser looks for, as numbers
      *---------------------------------------------------------------
       01 T-BREW              PIC X(4) VALUE "BREW".
       01 K-BREW REDEFINES T-BREW BINARY-LONG.
       01 T-POST              PIC X(4) VALUE "POST".
       01 K-POST REDEFINES T-POST BINARY-LONG.
       01 T-SLASH-POT         PIC X(4) VALUE "/pot".
       01 K-SLASH-POT REDEFINES T-SLASH-POT BINARY-LONG.
       01 T-STOP              PIC X(4) VALUE "stop".
       01 K-STOP REDEFINES T-STOP BINARY-LONG.
       01 T-HTTP-1-1          PIC X(8) VALUE "HTTP/1.1".
       01 K-HTTP-1-1 REDEFINES T-HTTP-1-1 BINARY-DOUBLE.
       01 T-CONTENT-1         PIC X(8) VALUE "Content-".
       01 K-CONTENT-1 REDEFINES T-CONTENT-1 BINARY-DOUBLE.
       01 T-CONTENT-T         PIC X(8) VALUE "Type: me".
       01 K-CONTENT-T REDEFINES T-CONTENT-T BINARY-DOUBLE.
       01 T-CONTENT-L         PIC X(8) VALUE "Length: ".
       01 K-CONTENT-L REDEFINES T-CONTENT-L BINARY-DOUBLE.
       01 T-ACCEPT-1          PIC X(8) VALUE "Accept-A".
       01 K-ACCEPT-1 REDEFINES T-ACCEPT-1 BINARY-DOUBLE.
       01 T-ACCEPT-2          PIC X(8) VALUE "dditions".
       01 K-ACCEPT-2 REDEFINES T-ACCEPT-2 BINARY-DOUBLE.
      *---------------------------------------------------------------
      * the heads of the answers, up to the value of Content-Length
      *---------------------------------------------------------------
       01 HEAD-200-NO.
          05 FILLER PIC X(15) VALUE "HTTP/1.1 200 OK".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(24) VALUE "Content-Type: text/plain".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(8) VALUE "Safe: no".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(16) VALUE "Content-Length: ".
       01 HEAD-200-AWAKE.
          05 FILLER PIC X(15) VALUE "HTTP/1.1 200 OK".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(24) VALUE "Content-Type: text/plain".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(19) VALUE "Safe: if-user-awake".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(16) VALUE "Content-Length: ".
       01 HEAD-406.
          05 FILLER PIC X(27) VALUE "HTTP/1.1 406 Not Acceptable".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(24) VALUE "Content-Type: text/plain".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(16) VALUE "Content-Length: ".
       01 HEAD-418.
          05 FILLER PIC X(25) VALUE "HTTP/1.1 418 I'm a teapot".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(24) VALUE "Content-Type: text/plain".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(16) VALUE "Content-Length: ".
       01 HEAD-400.
          05 FILLER PIC X(24) VALUE "HTTP/1.1 400 Bad Request".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(24) VALUE "Content-Type: text/plain".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(17) VALUE "Connection: close".
          05 FILLER PIC X(2)  VALUE X"0D0A".
          05 FILLER PIC X(16) VALUE "Content-Length: ".
       01 HEAD-END            PIC X(4) VALUE X"0D0A0D0A".
       01 TEAPOT-BODY         PIC X(15) VALUE "short and stout".
       01 STOP-BODY           PIC X(7) VALUE "stopped".
       01 BLACK-BODY          PIC X(5) VALUE "black".
       01 BAD-BODY            PIC X(11) VALUE "bad request".

       PROCEDURE DIVISION.
       MAIN-PARA.
           PERFORM INIT-TABLES
           PERFORM COUNT-CPUS
           PERFORM FORK-WORKERS
           PERFORM TRY-URING
           IF NOT IS-CHILD
               IF URING = 1
                   DISPLAY "pot: io_uring"
               ELSE
                   DISPLAY "pot: epoll"
               END-IF
           END-IF
           PERFORM OPEN-LISTENER
           IF URING = 1
               GO TO WAIT-URING
           END-IF
           MOVE 0 TO NEV
           MOVE 0 TO EI
           GO TO NEXT-EVENT.

      *---------------------------------------------------------------
      * start-up
      *---------------------------------------------------------------
       INIT-TABLES.
           PERFORM VARYING MI FROM 1 BY 1 UNTIL MI > 14
               MOVE 13 TO MV
               PERFORM UNTIL MV < 1
                   OR MENU-NAME(MI)(MV:1) NOT = SPACE
                   SUBTRACT 1 FROM MV
               END-PERFORM
               MOVE MV TO MENU-LEN(MI)
           END-PERFORM
           PERFORM VARYING MI FROM 1 BY 1 UNTIL MI > K-NSCH
               MOVE 36 TO MV
               PERFORM UNTIL MV < 1
                   OR SCH-BYTE(MI MV) NOT = 32
                   SUBTRACT 1 FROM MV
               END-PERFORM
               MOVE MV TO SCH-LEN(MI)
           END-PERFORM
      *    the 406 body: the menu in the RFC's order, joined by ", "
           MOVE 0 TO MENU-BLEN
           PERFORM VARYING MI FROM 1 BY 1 UNTIL MI > 14
               IF MI > 1
                   MOVE ", " TO MENU-BODY(MENU-BLEN + 1:2)
                   ADD 2 TO MENU-BLEN
               END-IF
               MOVE MENU-LEN(MI) TO MV
               MOVE MENU-NAME(MI)(1:MV) TO MENU-BODY(MENU-BLEN + 1:MV)
               ADD MV TO MENU-BLEN
           END-PERFORM
      *    what the parser compares a name with
           PERFORM VARYING HX FROM 1 BY 1 UNTIL HX > 400
               MOVE 0 TO MENU-AT(HX)
           END-PERFORM
           PERFORM VARYING MI FROM 1 BY 1 UNTIL MI > 14
               MOVE MENU-LEN(MI) TO MV
               MOVE SPACES TO MENU-OUT(MI)
               MOVE MENU-NAME(MI)(1:MV) TO MENU-OUT(MI)(1:MV)
               MOVE ", " TO MENU-OUT(MI)(MV + 1:2)
               MOVE MV TO MENU-OLEN(MI)
               ADD 2 TO MENU-OLEN(MI)
               MOVE MENU-NAME(MI)(1:1) TO BYTE-X
               MOVE MV TO HX
               MULTIPLY 7 BY HX
               ADD BYTE-N TO HX
               MOVE MI TO MENU-AT(HX)
               IF MV > 7
                   MOVE MENU-NAME(MI)(1:8) TO X8
                   MOVE N8 TO MENU-HEAD8(MI)
                   MOVE MENU-NAME(MI)(MV - 7:8) TO X8
                   MOVE N8 TO MENU-TAIL8(MI)
               END-IF
               IF MV > 3
                   MOVE MENU-NAME(MI)(1:4) TO X4
                   MOVE N4 TO MENU-HEAD4(MI)
                   MOVE MENU-NAME(MI)(MV - 3:4) TO X4
                   MOVE N4 TO MENU-TAIL4(MI)
               END-IF
           END-PERFORM.

       COUNT-CPUS.
           MOVE 0 TO NCPU
           CALL "sched_getaffinity" USING BY VALUE K-ZERO
                BY VALUE K-MASK-SIZE BY REFERENCE CPU-MASK
                RETURNING RC
           IF RC = 0
               PERFORM VARYING MI FROM 1 BY 1 UNTIL MI > 128
                   MOVE CPU-BYTE(MI) TO MV
                   MOVE 128 TO MR
                   PERFORM UNTIL MR < 1
                       IF MV >= MR
                           SUBTRACT MR FROM MV
                           ADD 1 TO NCPU
                       END-IF
                       EVALUATE MR
                           WHEN 128 MOVE 64 TO MR
                           WHEN 64  MOVE 32 TO MR
                           WHEN 32  MOVE 16 TO MR
                           WHEN 16  MOVE 8 TO MR
                           WHEN 8   MOVE 4 TO MR
                           WHEN 4   MOVE 2 TO MR
                           WHEN 2   MOVE 1 TO MR
                           WHEN OTHER MOVE 0 TO MR
                       END-EVALUATE
                   END-PERFORM
               END-PERFORM
           END-IF
           IF NCPU < 1
               MOVE 1 TO NCPU
           END-IF.

       FORK-WORKERS.
      *    the first process forks one child per further CPU, and then
      *    serves as well
           MOVE 1 TO WI
           PERFORM UNTIL WI >= NCPU OR IS-CHILD
               CALL "fork" RETURNING RC
               IF RC = 0
                   SET IS-CHILD TO TRUE
               END-IF
               ADD 1 TO WI
           END-PERFORM.

      *---------------------------------------------------------------
      * io_uring: set up, or leave URING 0 for the epoll loop
      *---------------------------------------------------------------
       TRY-URING.
      *    an area's address: strtol finds no digits in it, and so
      *    stores where it started
           MOVE "X" TO OB(1:1)
           CALL "strtol" USING BY REFERENCE OB
                BY REFERENCE OB-ADDR BY VALUE K-TEN
           MOVE "X" TO RING-AREA(1:1)
           CALL "strtol" USING BY REFERENCE RING-AREA
                BY REFERENCE AREA-ADDR BY VALUE K-TEN
      *    the distance to the next page boundary
           MOVE AA-LOW TO ALN
      *    gcobol 16 takes the sign of the item that AA-LOW redefines
           IF ALN < 0
               ADD 65536 TO ALN
           END-IF
           PERFORM UNTIL ALN < 4096
               SUBTRACT 4096 FROM ALN
           END-PERFORM
           IF ALN > 0
               MOVE 4096 TO UI
               SUBTRACT ALN FROM UI
               MOVE UI TO ALN
           END-IF
           MOVE AREA-ADDR TO RING-BASE
           ADD ALN TO RING-BASE
           MOVE ALN TO BASE-L
           DIVIDE 8 INTO BASE-L
           MULTIPLY 8 BY BASE-L
           IF BASE-L NOT = ALN
               EXIT PARAGRAPH
           END-IF
           DIVIDE 4 INTO BASE-L
           MOVE LOW-VALUES TO RING-AREA
      *    the rings in the first page, the entries in the second
           MOVE LOW-VALUES TO RPARAMS
           MOVE K-SETUP-FLAGS TO RP-FLAGS
           MOVE K-CQ-N TO RP-CQ-ENTRIES
           MOVE RING-BASE TO CQO-UADDR
           MOVE RING-BASE TO SQO-UADDR
           ADD 4096 TO SQO-UADDR
           CALL "syscall" USING BY VALUE K-SYS-SETUP
                BY VALUE K-RING-QD BY REFERENCE RPARAMS
                BY VALUE K-D0 BY VALUE K-D0 BY VALUE K-D0
                BY VALUE K-D0 RETURNING UFD
           IF UFD < 0
               EXIT PARAGRAPH
           END-IF
           MOVE UFD TO U-FD
      *    128 completions of 16 bytes and 64 slot numbers of 4 must
      *    end inside the page
           IF RP-SQ-ENTRIES NOT = 64 OR RP-CQ-ENTRIES NOT = 128
                   OR CQO-CQES > 2048 OR SQO-ARRAY > 3840
               CALL "close" USING BY VALUE UFD RETURNING RC
               EXIT PARAGRAPH
           END-IF
           MOVE SQO-TAIL TO I-SQ-TAIL
           DIVIDE 4 INTO I-SQ-TAIL
           ADD BASE-L TO I-SQ-TAIL
           ADD 1 TO I-SQ-TAIL
           MOVE CQO-HEAD TO I-CQ-HEAD
           DIVIDE 4 INTO I-CQ-HEAD
           ADD BASE-L TO I-CQ-HEAD
           ADD 1 TO I-CQ-HEAD
           MOVE CQO-TAIL TO I-CQ-TAIL
           DIVIDE 4 INTO I-CQ-TAIL
           ADD BASE-L TO I-CQ-TAIL
           ADD 1 TO I-CQ-TAIL
           MOVE CQO-CQES TO I-CQES
           DIVIDE 4 INTO I-CQES
           ADD BASE-L TO I-CQES
           ADD 1 TO I-CQES
      *    submission slot i holds entry i, for good
           MOVE SQO-ARRAY TO SX
           DIVIDE 4 INTO SX
           ADD BASE-L TO SX
           ADD 1 TO SX
           PERFORM VARYING UI FROM 0 BY 1 UNTIL UI >= K-SQ-N
               MOVE UI TO RL(SX)
               ADD 1 TO SX
           END-PERFORM
           MOVE BASE-L TO I-SQES
           ADD 1025 TO I-SQES
      *    the buffer ring, two BINARY-DOUBLEs to a slot; its tail is
      *    the last BINARY-SHORT of the first
           MOVE BASE-L TO I-BRING
           DIVIDE 2 INTO I-BRING
           ADD 1025 TO I-BRING
           MOVE BASE-L TO I-BTAIL
           ADD BASE-L TO I-BTAIL
           ADD 4104 TO I-BTAIL
      *    the received bytes land in 256 buffers of 4096
           MOVE RING-BASE TO AREA-ADDR
           ADD 12288 TO AREA-ADDR
           MOVE ALN TO BUF-P
           ADD 12289 TO BUF-P
           MOVE I-BRING TO BX
           PERFORM VARYING UI FROM 1 BY 1 UNTIL UI > K-NBUF
               MOVE AREA-ADDR TO BUF-ADDR(UI)
               MOVE BUF-P TO BUF-OFF(UI)
               ADD K-BUF-SIZE TO AREA-ADDR
               ADD K-BUF-SIZE TO BUF-P
      *        a slot: the address, then the length, and the id above it
               MOVE BUF-ADDR(UI) TO RD(BX)
               ADD 1 TO BX
               MOVE UI TO U-SUB
               SUBTRACT 1 FROM U-SUB
               MULTIPLY 65536 BY U-SUB
               MULTIPLY 65536 BY U-SUB
               ADD K-BUF-SIZE TO U-SUB
               MOVE U-SUB TO RD(BX)
               ADD 1 TO BX
           END-PERFORM
           MOVE K-NBUF TO BT-TAIL
           MOVE LOW-VALUES TO BREG
           MOVE RING-BASE TO BREG-ADDR
           ADD 8192 TO BREG-ADDR
           MOVE K-NBUF TO BREG-ENTRIES
           CALL "syscall" USING BY VALUE K-SYS-REGISTER BY VALUE U-FD
                BY VALUE K-PBUF-RING BY REFERENCE BREG BY VALUE K-D1
                BY VALUE K-D0 BY VALUE K-D0 RETURNING RC
           IF RC NOT = 0
               CALL "close" USING BY VALUE UFD RETURNING RC
               EXIT PARAGRAPH
           END-IF
           MOVE 1 TO URING.

       OPEN-LISTENER.
      *    io_uring waits on a blocking listener; epoll needs it not to
           IF URING = 1
               CALL "socket" USING BY VALUE K-AF-INET
                    BY VALUE K-SOCK-STREAM BY VALUE K-ZERO
                    RETURNING LFD
           ELSE
               CALL "socket" USING BY VALUE K-AF-INET
                    BY VALUE K-SOCK-STREAM-NB BY VALUE K-ZERO
                    RETURNING LFD
           END-IF
           CALL "setsockopt" USING BY VALUE LFD BY VALUE K-SOL-SOCKET
                BY VALUE K-SO-REUSEADDR BY REFERENCE INT-ONE
                BY VALUE K-OPTLEN RETURNING RC
           CALL "setsockopt" USING BY VALUE LFD BY VALUE K-SOL-SOCKET
                BY VALUE K-SO-REUSEPORT BY REFERENCE INT-ONE
                BY VALUE K-OPTLEN RETURNING RC
      *    accepted sockets inherit TCP_NODELAY from their listener
           CALL "setsockopt" USING BY VALUE LFD BY VALUE K-IPPROTO-TCP
                BY VALUE K-TCP-NODELAY BY REFERENCE INT-ONE
                BY VALUE K-OPTLEN RETURNING RC
           CALL "bind" USING BY VALUE LFD BY REFERENCE LISTEN-ADDR
                BY VALUE K-ADDRLEN RETURNING RC
           IF RC NOT = 0
               DISPLAY "pot: cannot bind port 8080"
               STOP RUN
           END-IF
           CALL "listen" USING BY VALUE LFD BY VALUE K-BACKLOG
                RETURNING RC
           PERFORM STEER-CONNECTIONS
           IF URING = 1
               PERFORM ARM-ACCEPT
           ELSE
               CALL "epoll_create1" USING BY VALUE K-ZERO
                    RETURNING EPFD
               MOVE LFD TO EVI-FD
               CALL "epoll_ctl" USING BY VALUE EPFD
                    BY VALUE K-EPOLL-ADD BY VALUE LFD
                    BY REFERENCE EV-IN RETURNING RC
           END-IF.

       STEER-CONNECTIONS.
      *    strtol finds no digits, and stores where the text started
           CALL "strtol" USING BY REFERENCE STEER-CODE
                BY REFERENCE STEER-ADDR BY VALUE K-TEN
           MOVE NCPU TO STEER-MOD
           CALL "setsockopt" USING BY VALUE LFD BY VALUE K-SOL-SOCKET
                BY VALUE K-ATTACH-CBPF BY REFERENCE STEER-PROG
                BY VALUE K-FPROG-LEN RETURNING RC.

      *---------------------------------------------------------------
      * The event loop. From here to the answer's send, the code that
      * runs for every request is one chain of GO TOs over numbers.
      * gcobol compiles those to plain machine code. A PERFORM of a
      * paragraph, a comparison of characters and arithmetic inside a
      * subscript are calls into its runtime library, so only the
      * rare cases use them.
      *---------------------------------------------------------------
       NEXT-EVENT.
           IF URING = 1
               GO TO NEXT-CQE
           END-IF
           MOVE 1 TO OPOS
           ADD 1 TO EI
           IF EI > NEV
               CALL "epoll_wait" USING BY VALUE EPFD
                    BY REFERENCE EVENTS
                    BY VALUE K-MAXEV BY VALUE K-FOREVER RETURNING NEV
               MOVE 0 TO EI
               GO TO NEXT-EVENT
           END-IF
           MOVE EV-FD(EI) TO SFD
           IF SFD = LFD
               PERFORM ACCEPT-ONE
               GO TO NEXT-EVENT
           END-IF
           MOVE SFD TO CX
           ADD 1 TO CX
           MOVE C-LEN(CX) TO HELD
           IF HELD = 0
               CALL "recv" USING BY VALUE SFD BY REFERENCE WB
                    BY VALUE K-WB-SIZE BY VALUE K-ZERO
                    RETURNING WLEN
               IF WLEN < 1
                   MOVE WLEN TO NREAD
                   PERFORM READ-FAILED
                   GO TO NEXT-EVENT
               END-IF
           ELSE
               PERFORM READ-REST
               IF NREAD < 1
                   GO TO NEXT-EVENT
               END-IF
           END-IF
           GO TO ANSWER-READ.

      *---------------------------------------------------------------
      * the same with io_uring: submit what is queued, wait for at
      * least one completion, and handle every completion there is
      *---------------------------------------------------------------
       WAIT-URING.
           MOVE SQ-TAIL TO RL(I-SQ-TAIL)
           MOVE CQ-HEAD TO RL(I-CQ-HEAD)
           MOVE BT-TAIL TO RS2(I-BTAIL)
           MOVE NPEND TO U-SUB
           MOVE 0 TO NPEND
           CALL "syscall" USING BY VALUE K-SYS-ENTER BY VALUE U-FD
                BY VALUE U-SUB BY VALUE K-D1 BY VALUE K-D1
                BY VALUE K-D0 BY VALUE K-D0 RETURNING RC
           MOVE 1 TO OPOS
           MOVE RL(I-CQ-TAIL) TO CQ-END
           GO TO NEXT-CQE.

       NEXT-CQE.
           IF CQ-HEAD = CQ-END
               GO TO WAIT-URING
           END-IF
           MOVE CQ-IDX TO QX
           MULTIPLY 4 BY QX
           ADD I-CQES TO QX
           ADD 1 TO CQ-IDX
           IF CQ-IDX = K-CQ-N
               MOVE 0 TO CQ-IDX
           END-IF
      *    the ring counts in 32 bits, and starts over
           IF CQ-HEAD = 2147483647
               MOVE -2147483648 TO CQ-HEAD
           ELSE
               ADD 1 TO CQ-HEAD
           END-IF
           MOVE RL(QX) TO CX
           ADD 1 TO QX
           MOVE RL(QX) TO CQE-KIND
           ADD 1 TO QX
           MOVE RL(QX) TO CQE-RES
           ADD 1 TO QX
      *    the flags: bit 0 a buffer was used, bit 1 more to come, and
      *    the buffer's id in the upper 16 bits
           ADD QX TO QX
           MOVE RS2(QX) TO BID
           SUBTRACT 1 FROM QX
           MOVE RS2(QX) TO CQE-BITS
           PERFORM UNTIL CQE-BITS < 4
               SUBTRACT 4 FROM CQE-BITS
           END-PERFORM
           MOVE 0 TO CQE-MORE
           IF CQE-BITS > 1
               MOVE 1 TO CQE-MORE
               SUBTRACT 2 FROM CQE-BITS
           END-IF
           MOVE CQE-BITS TO CQE-HASBUF
           MOVE CX TO SFD
           SUBTRACT 1 FROM SFD
           IF CQE-KIND = 1 AND CQE-RES > 0 AND CQE-HASBUF = 1
               GO TO URING-RECEIVED
           END-IF
           IF CQE-KIND = 0
               PERFORM URING-ACCEPTED
           ELSE
               PERFORM URING-ENDED
           END-IF
           GO TO NEXT-CQE.

       URING-RECEIVED.
      *    out of the buffer, which goes back on its ring
           ADD 1 TO BID
           MOVE BUF-OFF(BID) TO BUF-P
           MOVE C-LEN(CX) TO HELD
           IF HELD = 0
               MOVE RING-AREA(BUF-P:CQE-RES) TO WB(1:CQE-RES)
               MOVE CQE-RES TO WLEN
           ELSE
               MOVE C-BUF(CX)(1:HELD) TO WB(1:HELD)
               MOVE HELD TO WPOS
               ADD 1 TO WPOS
               MOVE RING-AREA(BUF-P:CQE-RES) TO WB(WPOS:CQE-RES)
               MOVE HELD TO WLEN
               ADD CQE-RES TO WLEN
           END-IF
           MOVE BT-IDX TO BX
           ADD BX TO BX
           ADD I-BRING TO BX
           MOVE BUF-ADDR(BID) TO RD(BX)
      *    its length and id, as the four BINARY-SHORTs after that
           MULTIPLY 4 BY BX
           ADD 1 TO BX
           MOVE K-BUF-SIZE TO RS2(BX)
           ADD 1 TO BX
           MOVE 0 TO RS2(BX)
           ADD 1 TO BX
           SUBTRACT 1 FROM BID
           MOVE BID TO RS2(BX)
           ADD 1 TO BT-IDX
           IF BT-IDX = K-NBUF
               MOVE 0 TO BT-IDX
           END-IF
           ADD 1 TO BT-TAIL
           IF BT-TAIL = 65536
               MOVE 0 TO BT-TAIL
           END-IF
           IF C-STATE(CX) NOT = 1
               PERFORM URING-ENDED
               GO TO NEXT-CQE
           END-IF
           IF CQE-MORE = 0
               MOVE SFD TO NFD
               PERFORM ARM-RECV
           END-IF
           MOVE OPOS TO OSTART
           GO TO ANSWER-READ.

      *---------------------------------------------------------------
      * WB(1:WLEN) has what was read. A sentinel LF after it ends
      * every scan.
      *---------------------------------------------------------------
       ANSWER-READ.
           MOVE WLEN TO Q
           ADD 1 TO Q
           MOVE 10 TO WN(Q)
           MOVE 1 TO RS
           MOVE 0 TO CLOSING
           GO TO PARSE-REQUEST.

      *---------------------------------------------------------------
      * one request from RS. Every whole request in WB(1:WLEN) is
      * answered in order; what is left waits for the next read.
      *---------------------------------------------------------------
       PARSE-REQUEST.
           MOVE RS TO Q
           MOVE 0 TO ASKS-CLOSE
      *    the method, up to its space
           MOVE WB(RS:4) TO X4
           IF N4 = K-BREW OR N4 = K-POST
               ADD 4 TO Q
           END-IF
           PERFORM UNTIL WN(Q) = 32 OR WN(Q) = 10
               ADD 1 TO Q
           END-PERFORM
           IF WN(Q) = 10
               GO TO SHORT-LINE
           END-IF
      *    the target, up to its space: /pot-N is read on the way
           ADD 1 TO Q
           MOVE Q TO T1
           MOVE 0 TO POT-KIND
           MOVE WB(Q:4) TO X4
           IF N4 = K-SLASH-POT
               ADD 4 TO Q
               IF WN(Q) = 45
                   ADD 1 TO Q
                   IF WN(Q) = 48
                       MOVE 2 TO POT-KIND
                       ADD 1 TO Q
                   ELSE
                       IF WN(Q) > 48 AND WN(Q) < 58
                           MOVE 1 TO POT-KIND
                           ADD 1 TO Q
                       END-IF
                   END-IF
      *            more than one digit: PARSE-TARGET reads it again
                   IF WN(Q) NOT = 32
                       MOVE 0 TO POT-KIND
                   END-IF
               END-IF
           END-IF
           PERFORM UNTIL WN(Q) = 32 OR WN(Q) = 10
               ADD 1 TO Q
           END-PERFORM
           IF WN(Q) = 10
               GO TO SHORT-LINE
           END-IF
           MOVE Q TO T2
      *    the rest of the request line
           ADD 1 TO Q
           MOVE WB(Q:8) TO X8
           IF N8 = K-HTTP-1-1
               ADD 8 TO Q
           END-IF
           PERFORM UNTIL WN(Q) = 10
               ADD 1 TO Q
           END-PERFORM
           IF Q > WLEN
               GO TO KEEP-REST
           END-IF
           MOVE 0 TO CL
           MOVE 0 TO AA-S
           MOVE Q TO H
           ADD 1 TO H
           GO TO PARSE-HEADER.

      *    a request line ended early: bad, or not all there yet
       SHORT-LINE.
           IF Q > WLEN
               GO TO KEEP-REST
           END-IF
           GO TO BAD-REQUEST.

      *---------------------------------------------------------------
      * a header line from H; an empty one ends the head. The usual
      * spellings are matched eight bytes at a time.
      *---------------------------------------------------------------
       PARSE-HEADER.
           IF H > WLEN
               GO TO KEEP-REST
           END-IF
           MOVE WN(H) TO B1
           MOVE H TO E
           IF B1 = 13
               IF H >= WLEN
                   GO TO KEEP-REST
               END-IF
               MOVE H TO BS
               ADD 2 TO BS
               GO TO PARSE-BODY
           END-IF
           IF B1 = 10
               MOVE H TO BS
               ADD 1 TO BS
               GO TO PARSE-BODY
           END-IF
           IF B1 = 67
               MOVE WB(H:16) TO X16
               IF N16-1 = K-CONTENT-1
                   IF N16-2 = K-CONTENT-T
                       ADD 16 TO E
                       PERFORM UNTIL WN(E) = 10
                           ADD 1 TO E
                       END-PERFORM
                       IF E > WLEN
                           GO TO KEEP-REST
                       END-IF
                       MOVE E TO H
                       ADD 1 TO H
                       GO TO PARSE-HEADER
                   END-IF
                   IF N16-2 = K-CONTENT-L
      *                one digit and the line's end
                       ADD 16 TO E
                       MOVE WN(E) TO DGT
                       MOVE E TO P
                       ADD 1 TO P
                       IF DGT > 47 AND DGT < 58 AND WN(P) = 13
                           ADD 1 TO P
                           IF WN(P) = 10 AND P <= WLEN
                               SUBTRACT 48 FROM DGT
                               MOVE DGT TO CL
                               MOVE P TO H
                               ADD 1 TO H
                               GO TO PARSE-HEADER
                           END-IF
                       END-IF
                   END-IF
               END-IF
               PERFORM FIND-LINE-END
               IF E > WLEN
                   GO TO KEEP-REST
               END-IF
               IF LL >= 15
                   PERFORM HEADER-C
               END-IF
               MOVE E TO H
               ADD 1 TO H
               GO TO PARSE-HEADER
           END-IF
           IF B1 = 65
               MOVE WB(H:16) TO X16
               IF N16-1 = K-ACCEPT-1 AND N16-2 = K-ACCEPT-2
                   ADD 16 TO E
                   IF WN(E) = 58
                       ADD 1 TO E
                       MOVE E TO P
                       PERFORM UNTIL WN(E) = 10
                           ADD 1 TO E
                       END-PERFORM
                       IF E > WLEN
                           GO TO KEEP-REST
                       END-IF
                       MOVE P TO AA-S
                       MOVE E TO AA-E
                       SUBTRACT 1 FROM AA-E
                       IF WN(AA-E) = 13
                           SUBTRACT 1 FROM AA-E
                       END-IF
                       MOVE E TO H
                       ADD 1 TO H
                       GO TO PARSE-HEADER
                   END-IF
               END-IF
           END-IF
           IF B1 = 65 OR B1 = 97 OR B1 = 99
               PERFORM FIND-LINE-END
               IF E > WLEN
                   GO TO KEEP-REST
               END-IF
               IF B1 = 99
                   IF LL >= 15
                       PERFORM HEADER-C
                   END-IF
               ELSE
                   IF LL >= 17
                       PERFORM HEADER-ADDITIONS
                   END-IF
               END-IF
               MOVE E TO H
               ADD 1 TO H
               GO TO PARSE-HEADER
           END-IF
      *    a header this pot doesn't read
           PERFORM UNTIL WN(E) = 10
               ADD 1 TO E
           END-PERFORM
           IF E > WLEN
               GO TO KEEP-REST
           END-IF
           MOVE E TO H
           ADD 1 TO H
           GO TO PARSE-HEADER.

      *---------------------------------------------------------------
      * the body: Content-Length bytes from BS. Then what to answer.
      *---------------------------------------------------------------
       PARSE-BODY.
           MOVE BS TO E
           ADD CL TO E
      *    E is the byte after the body
           MOVE E TO Q
           SUBTRACT 1 FROM Q
           IF Q > WLEN
               GO TO KEEP-REST
           END-IF
           MOVE E TO RS
           IF ASKS-CLOSE = 1
               MOVE 1 TO CLOSING
           END-IF
           IF POT-KIND = 0
               PERFORM PARSE-TARGET
               IF POT-KIND = 0
                   GO TO BAD-REQUEST
               END-IF
           END-IF
      *    pot-0 is a teapot, whatever else the request asks for
           IF POT-KIND = 2
               MOVE HEAD-418 TO OB(OPOS:69)
               ADD 69 TO OPOS
               MOVE 15 TO BLEN
               MOVE 1 TO BODY-KIND
               GO TO PUT-LENGTH
           END-IF
           MOVE 0 TO NI
           MOVE 0 TO BLEN
           MOVE 0 TO ALCOHOL
           IF AA-S = 0
               GO TO BREWED
           END-IF
           MOVE AA-S TO P
           GO TO NEXT-ADDITION.

      *---------------------------------------------------------------
      * Accept-Additions: names, each with an optional ;q= weight. The
      * byte after AA-E is a CR or an LF, so it ends every scan.
      *---------------------------------------------------------------
       NEXT-ADDITION.
           PERFORM UNTIL WN(P) NOT = 32 AND WN(P) NOT = 44
                     AND WN(P) NOT = 9
               ADD 1 TO P
           END-PERFORM
           IF P > AA-E
               GO TO BREWED
           END-IF
      *    the name runs to , ; or whitespace
           MOVE P TO NS
           PERFORM UNTIL WN(P) < 33 OR WN(P) = 44 OR WN(P) = 59
               ADD 1 TO P
           END-PERFORM
           MOVE P TO NL
           SUBTRACT NS FROM NL
           IF NL < 3 OR NL > 13
               GO TO OFF-MENU
           END-IF
      *    its length and first letter say which it can be
           MOVE NL TO HX
           MULTIPLY 7 BY HX
           ADD WN(NS) TO HX
           MOVE MENU-AT(HX) TO KM
           IF KM = 0
               GO TO OFF-MENU
           END-IF
           IF MENU-LEN(KM) NOT = NL
               GO TO OFF-MENU
           END-IF
      *    its first and last eight bytes, or four, or every byte
           IF NL > 7
               MOVE WB(NS:8) TO X8
               IF N8 NOT = MENU-HEAD8(KM)
                   GO TO OFF-MENU
               END-IF
               MOVE P TO Q
               SUBTRACT 8 FROM Q
               MOVE WB(Q:8) TO X8
               IF N8 NOT = MENU-TAIL8(KM)
                   GO TO OFF-MENU
               END-IF
           ELSE
               IF NL > 3
                   MOVE WB(NS:4) TO X4
                   IF N4 NOT = MENU-HEAD4(KM)
                       GO TO OFF-MENU
                   END-IF
                   MOVE P TO Q
                   SUBTRACT 4 FROM Q
                   MOVE WB(Q:4) TO X4
                   IF N4 NOT = MENU-TAIL4(KM)
                       GO TO OFF-MENU
                   END-IF
               ELSE
                   MOVE NS TO Q
                   ADD 1 TO Q
                   IF WN(Q) NOT = 117
                       GO TO OFF-MENU
                   END-IF
                   ADD 1 TO Q
                   IF WN(Q) NOT = 109
                       GO TO OFF-MENU
                   END-IF
               END-IF
           END-IF
      *    the weight, in thousandths: 1, 1.0, 0.5, 0.25, 0.125, ...
           MOVE 1000 TO QV
           PERFORM UNTIL WN(P) NOT = 32 AND WN(P) NOT = 9
               ADD 1 TO P
           END-PERFORM
           PERFORM UNTIL WN(P) NOT = 59
               ADD 1 TO P
               PERFORM UNTIL WN(P) NOT = 32 AND WN(P) NOT = 9
                   ADD 1 TO P
               END-PERFORM
               IF WN(P) = 113 OR WN(P) = 81
                   ADD 1 TO P
                   PERFORM UNTIL WN(P) NOT = 32 AND WN(P) NOT = 9
                       ADD 1 TO P
                   END-PERFORM
                   IF WN(P) = 61
                       ADD 1 TO P
                       PERFORM UNTIL WN(P) NOT = 32 AND WN(P) NOT = 9
                           ADD 1 TO P
                       END-PERFORM
                       MOVE 0 TO QV
                       IF WN(P) = 48
                           ADD 1 TO P
                       ELSE
                           IF WN(P) = 49
                               MOVE 1000 TO QV
                               ADD 1 TO P
                           END-IF
                       END-IF
                       IF WN(P) = 46
                           ADD 1 TO P
                           MOVE 100 TO QW
                           PERFORM UNTIL WN(P) < 48 OR WN(P) > 57
                               MOVE WN(P) TO QD
                               SUBTRACT 48 FROM QD
                               IF QW = 100
                                   MULTIPLY 100 BY QD
                                   MOVE 10 TO QW
                               ELSE
                                   IF QW = 10
                                       MULTIPLY 10 BY QD
                                       MOVE 1 TO QW
                                   ELSE
                                       IF QW = 1
                                           MOVE 0 TO QW
                                       ELSE
                                           MOVE 0 TO QD
                                       END-IF
                                   END-IF
                               END-IF
                               ADD QD TO QV
                               ADD 1 TO P
                           END-PERFORM
                       END-IF
                   END-IF
               END-IF
      *        skip what is left of this parameter
               PERFORM UNTIL WN(P) = 44 OR WN(P) = 59 OR P > AA-E
                   ADD 1 TO P
               END-PERFORM
           END-PERFORM
           IF QV > 0 AND NI < 64
               IF KM >= K-ALC-FIRST
                   MOVE 1 TO ALCOHOL
               END-IF
               ADD MENU-OLEN(KM) TO BLEN
      *        into its place: heaviest first, equal weights in the
      *        order they came
               ADD 1 TO NI
               MOVE NI TO JJ
               MOVE NI TO J1
               SUBTRACT 1 FROM J1
               PERFORM UNTIL J1 < 1
                   IF IT-Q(J1) >= QV
                       MOVE 0 TO J1
                   ELSE
                       MOVE IT-M(J1) TO IT-M(JJ)
                       MOVE IT-Q(J1) TO IT-Q(JJ)
                       SUBTRACT 1 FROM JJ
                       SUBTRACT 1 FROM J1
                   END-IF
               END-PERFORM
               MOVE KM TO IT-M(JJ)
               MOVE QV TO IT-Q(JJ)
           END-IF
           GO TO NEXT-ADDITION.

      *---------------------------------------------------------------
      * the answers' heads, up to the value of Content-Length
      *---------------------------------------------------------------
       BREWED.
           IF ALCOHOL = 1
               MOVE HEAD-200-NO TO OB(OPOS:69)
               ADD 69 TO OPOS
           ELSE
               MOVE HEAD-200-AWAKE TO OB(OPOS:80)
               ADD 80 TO OPOS
           END-IF
           IF CL >= 4
               MOVE WB(BS:4) TO X4
               IF N4 = K-STOP
                   MOVE 7 TO BLEN
                   MOVE 3 TO BODY-KIND
                   GO TO PUT-LENGTH
               END-IF
           END-IF
           IF NI = 0
               MOVE 5 TO BLEN
               MOVE 4 TO BODY-KIND
           ELSE
      *        no ", " after the last one
               SUBTRACT 2 FROM BLEN
               MOVE 5 TO BODY-KIND
           END-IF
           GO TO PUT-LENGTH.

       OFF-MENU.
           MOVE HEAD-406 TO OB(OPOS:71)
           ADD 71 TO OPOS
           MOVE MENU-BLEN TO BLEN
           MOVE 2 TO BODY-KIND
           GO TO PUT-LENGTH.

      *    a request this pot can't read ends the connection
       BAD-REQUEST.
           MOVE HEAD-400 TO OB(OPOS:87)
           ADD 87 TO OPOS
           MOVE 11 TO BLEN
           MOVE 6 TO BODY-KIND
           MOVE 1 TO CLOSING
           GO TO PUT-LENGTH.

      *    BLEN, the head's end, and the body
       PUT-LENGTH.
           IF BLEN < 10
               MOVE BLEN TO MV
               ADD 48 TO MV
               MOVE MV TO OBN(OPOS)
               ADD 1 TO OPOS
           ELSE
               MOVE BLEN TO MV
               IF MV > 99
                   MOVE 48 TO DGT
                   PERFORM UNTIL MV < 100
                       SUBTRACT 100 FROM MV
                       ADD 1 TO DGT
                   END-PERFORM
                   MOVE DGT TO OBN(OPOS)
                   ADD 1 TO OPOS
               END-IF
      *        two digits: how many tens, then the rest
               MOVE 48 TO DGT
               PERFORM UNTIL MV < 10
                   SUBTRACT 10 FROM MV
                   ADD 1 TO DGT
               END-PERFORM
               MOVE DGT TO OBN(OPOS)
               ADD 1 TO OPOS
               ADD 48 TO MV
               MOVE MV TO OBN(OPOS)
               ADD 1 TO OPOS
           END-IF
           MOVE HEAD-END TO OB(OPOS:4)
           ADD 4 TO OPOS
           IF BODY-KIND = 5
      *        each name with its ", "; the next one or the next
      *        answer overwrites what is too much
               MOVE OPOS TO P
               MOVE 1 TO II
               PERFORM UNTIL II > NI
                   MOVE IT-M(II) TO KM
                   MOVE MENU-OUT(KM) TO OB(P:16)
                   ADD MENU-OLEN(KM) TO P
                   ADD 1 TO II
               END-PERFORM
           ELSE
               IF BODY-KIND = 1
                   MOVE TEAPOT-BODY TO OB(OPOS:15)
               END-IF
               IF BODY-KIND = 2
                   MOVE MENU-BODY(1:BLEN) TO OB(OPOS:BLEN)
               END-IF
               IF BODY-KIND = 3
                   MOVE STOP-BODY TO OB(OPOS:7)
               END-IF
               IF BODY-KIND = 4
                   MOVE BLACK-BODY TO OB(OPOS:5)
               END-IF
               IF BODY-KIND = 6
                   MOVE BAD-BODY TO OB(OPOS:11)
               END-IF
           END-IF
           ADD BLEN TO OPOS
           IF CLOSING = 0 AND RS <= WLEN
               IF OPOS > K-OB-FLUSH
                   PERFORM SEND-ANSWERS
                   IF CLOSING = 1
                       PERFORM CLOSE-CONN
                       GO TO NEXT-EVENT
                   END-IF
               END-IF
               GO TO PARSE-REQUEST
           END-IF
           GO TO KEEP-REST.

      *---------------------------------------------------------------
      * the answers go out in one send; the start of a request that is
      * still coming is kept
      *---------------------------------------------------------------
       KEEP-REST.
           IF URING = 1
               IF OPOS > OSTART
                   PERFORM QUEUE-SEND
               END-IF
               GO TO KEEP-REST-2
           END-IF
           IF OPOS > 1
               MOVE OPOS TO OLEN
               SUBTRACT 1 FROM OLEN
               CALL "send" USING BY VALUE SFD BY REFERENCE OB
                    BY VALUE OLEN BY VALUE K-NOSIGNAL
                    RETURNING NSENT
               IF NSENT NOT = OLEN
                   PERFORM SEND-REST
               END-IF
           END-IF
           GO TO KEEP-REST-2.

       KEEP-REST-2.
           IF CLOSING = 1
               PERFORM CLOSE-CONN
               GO TO NEXT-EVENT
           END-IF
           IF RS > WLEN
               IF HELD > 0
                   MOVE 0 TO C-LEN(CX)
               END-IF
               GO TO NEXT-EVENT
           END-IF
           PERFORM HOLD-REST
           GO TO NEXT-EVENT.

      *---------------------------------------------------------------
      * from here on, the rare cases, as PERFORMed paragraphs
      *---------------------------------------------------------------
      *    one connection per event: the next wait reports any other
       ACCEPT-ONE.
           CALL "accept4" USING BY VALUE LFD BY VALUE K-ZERO
                BY VALUE K-ZERO BY VALUE K-NONBLOCK
                RETURNING NFD
           IF NFD >= K-MAXFD
               CALL "close" USING BY VALUE NFD RETURNING RC
           ELSE
               IF NFD >= 0
                   MOVE NFD TO CX
                   ADD 1 TO CX
                   MOVE 0 TO C-LEN(CX)
                   MOVE NFD TO EVI-FD
                   CALL "epoll_ctl" USING BY VALUE EPFD
                        BY VALUE K-EPOLL-ADD BY VALUE NFD
                        BY REFERENCE EV-IN RETURNING RC
               END-IF
           END-IF.

      *    read after what an earlier read left
       READ-REST.
           MOVE C-BUF(CX)(1:HELD) TO WB(1:HELD)
           MOVE HELD TO WPOS
           ADD 1 TO WPOS
           MOVE K-WB-SIZE TO AVAIL
           SUBTRACT HELD FROM AVAIL
           CALL "recv" USING BY VALUE SFD BY REFERENCE WB(WPOS:AVAIL)
                BY VALUE AVAIL BY VALUE K-ZERO RETURNING NREAD
           IF NREAD < 1
               PERFORM READ-FAILED
           ELSE
               MOVE HELD TO WLEN
               ADD NREAD TO WLEN
           END-IF.

      *    0 is the peer's close; -1 with EPOLLERR or EPOLLHUP is an
      *    error, and -1 without them is a spurious wake
       READ-FAILED.
           IF NREAD = 0 OR EV-MASK(EI) >= 8
               PERFORM CLOSE-CONN
           END-IF.

       CLOSE-CONN.
           IF URING = 1
      *        what is queued goes first; the armed receive then ends,
      *        and URING-ENDED closes the socket
               PERFORM FLUSH-URING
               CALL "shutdown" USING BY VALUE SFD BY VALUE K-SHUT-RDWR
                    RETURNING RC
               MOVE 2 TO C-STATE(CX)
           ELSE
               CALL "close" USING BY VALUE SFD RETURNING RC
           END-IF
           MOVE 0 TO C-LEN(CX).

       HOLD-REST.
           MOVE WLEN TO REM
           SUBTRACT RS FROM REM
           ADD 1 TO REM
           IF REM > K-HOLD-SIZE
               PERFORM CLOSE-CONN
           ELSE
               MOVE WB(RS:REM) TO C-BUF(CX)(1:REM)
               MOVE REM TO C-LEN(CX)
           END-IF.

      *    a long run of pipelined answers goes out before it's full
       SEND-ANSWERS.
           IF URING = 1
               PERFORM QUEUE-SEND
               PERFORM FLUSH-URING
           ELSE
               MOVE OPOS TO OLEN
               SUBTRACT 1 FROM OLEN
               MOVE 0 TO NSENT
               PERFORM SEND-REST
           END-IF
           MOVE 1 TO OSTART
           MOVE 1 TO OPOS.

      *    what is left of OB(1:OLEN) after its first NSENT bytes
       SEND-REST.
           MOVE 0 TO SEND-FAILED
           MOVE 1 TO SPOS
           IF NSENT < 0
               MOVE 1 TO SEND-FAILED
           ELSE
               ADD NSENT TO SPOS
           END-IF
           PERFORM UNTIL SPOS > OLEN OR SEND-FAILED = 1
               MOVE OLEN TO SLEFT
               SUBTRACT SPOS FROM SLEFT
               ADD 1 TO SLEFT
               CALL "send" USING BY VALUE SFD
                    BY REFERENCE OB(SPOS:SLEFT) BY VALUE SLEFT
                    BY VALUE K-NOSIGNAL RETURNING NSENT
               IF NSENT > 0
                   ADD NSENT TO SPOS
               ELSE
                   MOVE 1 TO SEND-FAILED
               END-IF
           END-PERFORM
           IF SEND-FAILED = 1
               MOVE 1 TO CLOSING
           END-IF.

      *---------------------------------------------------------------
      * io_uring: submissions and the rarer completions
      *---------------------------------------------------------------
      *    SX is the next submission slot. The kernel has read a slot
      *    once the CALL that submits it is back.
       NEXT-SQE.
           IF NPEND = K-SQ-N
               PERFORM FLUSH-URING
           END-IF
           MOVE SQ-IDX TO SX
           MULTIPLY 16 BY SX
           ADD I-SQES TO SX
           ADD 1 TO SQ-IDX
           IF SQ-IDX = K-SQ-N
               MOVE 0 TO SQ-IDX
           END-IF
           IF SQ-TAIL = 2147483647
               MOVE -2147483648 TO SQ-TAIL
           ELSE
               ADD 1 TO SQ-TAIL
           END-IF
           ADD 1 TO NPEND.

       FLUSH-URING.
           IF NPEND > 0
               MOVE SQ-TAIL TO RL(I-SQ-TAIL)
               MOVE NPEND TO U-SUB
               MOVE 0 TO NPEND
               CALL "syscall" USING BY VALUE K-SYS-ENTER BY VALUE U-FD
                    BY VALUE U-SUB BY VALUE K-D0 BY VALUE K-D0
                    BY VALUE K-D0 BY VALUE K-D0 RETURNING RC
           END-IF.

      *    a multishot accept on the listener
       ARM-ACCEPT.
           PERFORM NEXT-SQE
           MOVE K-SQE-ACCEPT TO RL(SX)
           MOVE LFD TO RL(SX + 1)
           MOVE 0 TO RL(SX + 4)
           MOVE 0 TO RL(SX + 5)
           MOVE 0 TO RL(SX + 6)
           MOVE 0 TO RL(SX + 7)
           MOVE 1 TO RL(SX + 8)
           MOVE 0 TO RL(SX + 9).

      *    a multishot receive on NFD into the buffer ring
       ARM-RECV.
           PERFORM NEXT-SQE
           MOVE K-SQE-RECV TO RL(SX)
           ADD 1 TO SX
           MOVE NFD TO RL(SX)
           ADD 3 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           ADD 1 TO NFD
           MOVE NFD TO RL(SX)
           ADD 1 TO SX
           MOVE 1 TO RL(SX).

      *    OB from OSTART to before OPOS goes to SFD
       QUEUE-SEND.
           PERFORM NEXT-SQE
           MOVE K-SQE-SEND TO RL(SX)
           ADD 1 TO SX
           MOVE SFD TO RL(SX)
           ADD 5 TO SX
           MOVE OPOS TO OLEN
           SUBTRACT OSTART FROM OLEN
           MOVE OLEN TO RL(SX)
           ADD 1 TO SX
           MOVE K-SEND-FLAGS TO RL(SX)
           ADD 1 TO SX
           MOVE CX TO RL(SX)
           ADD 1 TO SX
           MOVE 2 TO RL(SX)
      *    the address, two BINARY-DOUBLEs into the slot
           SUBTRACT 5 FROM SX
           DIVIDE 2 INTO SX
           ADD 1 TO SX
           MOVE OB-ADDR TO RD(SX)
           ADD OSTART TO RD(SX)
           SUBTRACT 1 FROM RD(SX)
           IF OPOS > K-OB-FLUSH
               PERFORM FLUSH-URING
               MOVE 1 TO OPOS
           END-IF.

       QUEUE-CLOSE.
           PERFORM NEXT-SQE
           MOVE K-SQE-CLOSE TO RL(SX)
           ADD 1 TO SX
           MOVE SFD TO RL(SX)
           ADD 3 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE 0 TO RL(SX)
           ADD 1 TO SX
           MOVE CX TO RL(SX)
           ADD 1 TO SX
           MOVE 3 TO RL(SX).

       URING-ACCEPTED.
           IF CQE-RES >= 0
               MOVE CQE-RES TO NFD
               IF NFD >= K-MAXFD
                   CALL "close" USING BY VALUE NFD RETURNING RC
               ELSE
                   MOVE NFD TO CX
                   ADD 1 TO CX
                   MOVE 0 TO C-LEN(CX)
                   MOVE 1 TO C-STATE(CX)
                   PERFORM ARM-RECV
               END-IF
           END-IF
           IF CQE-MORE = 0
               PERFORM ARM-ACCEPT
           END-IF.

      *    a send that failed, or a receive with nothing in it: 0 is
      *    the peer's close, out of buffers asks for a new receive, and
      *    anything else is an error
       URING-ENDED.
           IF CQE-KIND = 2
               IF C-STATE(CX) = 1
                   PERFORM CLOSE-CONN
               END-IF
           END-IF
           IF CQE-KIND = 1 AND CQE-MORE = 0
               IF CQE-RES = K-ENOBUFS AND C-STATE(CX) = 1
                   MOVE SFD TO NFD
                   PERFORM ARM-RECV
               ELSE
                   IF C-STATE(CX) > 0
                       PERFORM QUEUE-CLOSE
                       MOVE 0 TO C-STATE(CX)
                       MOVE 0 TO C-LEN(CX)
                   END-IF
               END-IF
           END-IF.

      *    E is the line's LF, LE its last byte without a CR, LL its
      *    length without one
       FIND-LINE-END.
           MOVE H TO E
           PERFORM UNTIL WN(E) = 10
               ADD 1 TO E
           END-PERFORM
           MOVE E TO LE
           SUBTRACT 1 FROM LE
           IF WN(LE) = 13
               SUBTRACT 1 FROM LE
           END-IF
           MOVE LE TO LL
           SUBTRACT H FROM LL
           ADD 1 TO LL.

       HEADER-ADDITIONS.
           MOVE WB(H:17) TO HN
           IF HN NOT = "Accept-Additions:"
               INSPECT HN CONVERTING "abcdefghijklmnopqrstuvwxyz"
                                  TO "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
               IF HN NOT = "ACCEPT-ADDITIONS:"
                   EXIT PARAGRAPH
               END-IF
           END-IF
           MOVE H TO AA-S
           ADD 17 TO AA-S
           MOVE LE TO AA-E.

       HEADER-C.
      *    the usual spellings first, then any case
           IF WB(H:13) = "Content-Type:"
               EXIT PARAGRAPH
           END-IF
           IF WB(H:15) = "Content-Length:"
               MOVE "CONTENT-LENGTH:" TO HN
           ELSE
               MOVE WB(H:15) TO HN
               INSPECT HN CONVERTING "abcdefghijklmnopqrstuvwxyz"
                                  TO "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
           END-IF
           IF HN(1:15) = "CONTENT-LENGTH:"
               MOVE H TO P
               ADD 15 TO P
               PERFORM UNTIL P > LE
                   OR (WN(P) NOT = 32 AND WN(P) NOT = 9)
                   ADD 1 TO P
               END-PERFORM
               MOVE 0 TO CL
               PERFORM UNTIL P > LE
                   OR WN(P) < 48 OR WN(P) > 57
                   MOVE WN(P) TO DGT
                   SUBTRACT 48 FROM DGT
      *            a body too long to keep needs no exact length
                   IF CL < 100000
                       MULTIPLY 10 BY CL
                       ADD DGT TO CL
                   END-IF
                   ADD 1 TO P
               END-PERFORM
               EXIT PARAGRAPH
           END-IF
           IF LL >= 16 AND HN(1:11) = "CONNECTION:"
               MOVE H TO P
               ADD 11 TO P
               PERFORM UNTIL P > LE
                   OR (WN(P) NOT = 32 AND WN(P) NOT = 9)
                   ADD 1 TO P
               END-PERFORM
               IF P <= LE
                   IF WN(P) = 99 OR WN(P) = 67
                       MOVE 1 TO ASKS-CLOSE
                   END-IF
               END-IF
           END-IF.

      *---------------------------------------------------------------
      * a target that isn't /pot-N with one digit: <coffee scheme>://
      * <host>/pot-N, or a longer number. Sets POT-KIND, 0 if it is
      * neither. The space at T2 ends the scans.
      *---------------------------------------------------------------
       PARSE-TARGET.
           MOVE 0 TO POT-KIND
           MOVE T1 TO PP
           IF WN(T1) NOT = 47
      *        the scheme runs to "://"
               MOVE T1 TO P
               PERFORM UNTIL WN(P) = 58 OR P >= T2
                   ADD 1 TO P
               END-PERFORM
               MOVE P TO SL
               SUBTRACT T1 FROM SL
               IF SL < 1 OR SL > 36
                   EXIT PARAGRAPH
               END-IF
               MOVE 0 TO KM
               PERFORM VARYING SI FROM 1 BY 1
                       UNTIL SI > K-NSCH OR KM > 0
                   IF SCH-LEN(SI) = SL
                       MOVE T1 TO Q
                       MOVE 1 TO II
                       PERFORM UNTIL II > SL
                           IF WN(Q) = SCH-BYTE(SI II)
                               ADD 1 TO Q
                               ADD 1 TO II
                           ELSE
                               MOVE 99 TO II
                           END-IF
                       END-PERFORM
                       IF II < 99
                           MOVE SI TO KM
                       END-IF
                   END-IF
               END-PERFORM
               IF KM = 0
                   EXIT PARAGRAPH
               END-IF
               ADD 1 TO P
               IF WN(P) NOT = 47
                   EXIT PARAGRAPH
               END-IF
               ADD 1 TO P
               IF WN(P) NOT = 47
                   EXIT PARAGRAPH
               END-IF
      *        then the authority, up to the path's "/"
               ADD 1 TO P
               PERFORM UNTIL WN(P) = 47 OR P >= T2
                   ADD 1 TO P
               END-PERFORM
               MOVE P TO PP
           END-IF
      *    "/pot-" and at least one digit
           MOVE WB(PP:4) TO X4
           IF N4 NOT = K-SLASH-POT
               EXIT PARAGRAPH
           END-IF
           ADD 4 TO PP
           IF WN(PP) NOT = 45
               EXIT PARAGRAPH
           END-IF
           ADD 1 TO PP
           IF PP >= T2
               EXIT PARAGRAPH
           END-IF
           MOVE 2 TO B1
           PERFORM UNTIL PP >= T2
               IF WN(PP) < 48 OR WN(PP) > 57
                   EXIT PARAGRAPH
               END-IF
               IF WN(PP) NOT = 48
                   MOVE 1 TO B1
               END-IF
               ADD 1 TO PP
           END-PERFORM
           MOVE B1 TO POT-KIND.
