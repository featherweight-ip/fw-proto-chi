// CHI types: opcode and field encodings, and the class-level flit structs
// (design §4). Synthesizable and fw-hdl-free.
//
// Encodings are transcribed from AMBA CHI Architecture Specification IHI0050
// Issue H, B13.10 (tables cited per type). Identifiers and encodings only; no
// specification text is reproduced.
//
// The flit structs are the CLASS-LEVEL form: every Issue H field at its widest
// (NodeID 16, Addr 52, Data 512, ...), so one flit type serves every link
// configuration and nothing above L0 is parameterized. Fields that share wire
// bits (ReturnNID / StashNID / DataTarget, ...) are packed unions here, so each
// alias has its own name and the storage is shared exactly as on the wire --
// a flit round-trips through pack/unpack unchanged whichever alias was set.
// The wire layout per configuration is L0's job (chi_pack, design §4).
// The enums and scalar typedefs are 4-state for RTL and simulation, and
// 2-state when read by fw-hdl's formal lifter (FW_FORMAL), whose static
// subset is 2-state. Nothing here relies on X.
`ifndef CHI_LOGIC
`ifdef FW_FORMAL
`define CHI_LOGIC bit
`else
`define CHI_LOGIC logic
`endif
`endif

package chi_types_pkg;
    // A package of encodings is an API: most constants are unused by any one
    // consumer.
    /* verilator lint_off UNUSEDPARAM */

    // ------------------------------------------------------------------
    // Widths (Issue H maxima)
    // ------------------------------------------------------------------
    localparam int CHI_NODEID_W_MAX = 16;   // B16.1.12: 7..16
    localparam int CHI_ADDR_W_MAX   = 52;   // B16.1.11: 44..52
    localparam int CHI_DATA_W_MAX   = 512;  // B16.1.13: 128/256/512
    localparam int CHI_BE_W_MAX     = CHI_DATA_W_MAX / 8;
    localparam int CHI_RSVDC_W_MAX  = 32;
    localparam int CHI_MPAM_W_MAX   = 15;
    localparam int CHI_TXNID_W      = 12;
    localparam int CHI_LINE_BYTES   = 64;

    typedef `CHI_LOGIC [CHI_NODEID_W_MAX-1:0] chi_nodeid_t;
    typedef `CHI_LOGIC [CHI_TXNID_W-1:0]      chi_txnid_t;
    typedef `CHI_LOGIC [CHI_ADDR_W_MAX-1:0]   chi_addr_t;

    // ------------------------------------------------------------------
    // REQ opcodes (B13.10.18.1, Table B13.12). 7 bits; Opcode[6]=1 is the
    // second column. Atomics are base + 3-bit sub-op (Table B13.13).
    // ------------------------------------------------------------------
    typedef enum `CHI_LOGIC [6:0] {
        CHI_REQ_LCRD_RETURN                  = 7'h00,
        CHI_REQ_READ_SHARED                  = 7'h01,
        CHI_REQ_READ_CLEAN                   = 7'h02,
        CHI_REQ_READ_ONCE                    = 7'h03,
        CHI_REQ_READ_NO_SNP                  = 7'h04,
        CHI_REQ_PCRD_RETURN                  = 7'h05,
        CHI_REQ_READ_UNIQUE                  = 7'h07,
        CHI_REQ_CLEAN_SHARED                 = 7'h08,
        CHI_REQ_CLEAN_INVALID                = 7'h09,
        CHI_REQ_MAKE_INVALID                 = 7'h0A,
        CHI_REQ_CLEAN_UNIQUE                 = 7'h0B,
        CHI_REQ_MAKE_UNIQUE                  = 7'h0C,
        CHI_REQ_EVICT                        = 7'h0D,
        CHI_REQ_CLEAN_INVALID_STORAGE        = 7'h0E,
        CHI_REQ_READ_NO_SNP_SEP              = 7'h11,
        CHI_REQ_CLEAN_SHARED_PERSIST_SEP     = 7'h13,
        CHI_REQ_DVM_OP                       = 7'h14,
        CHI_REQ_WRITE_EVICT_FULL             = 7'h15,
        CHI_REQ_WRITE_CLEAN_FULL             = 7'h17,
        CHI_REQ_WRITE_UNIQUE_PTL             = 7'h18,
        CHI_REQ_WRITE_UNIQUE_FULL            = 7'h19,
        CHI_REQ_WRITE_BACK_PTL               = 7'h1A,
        CHI_REQ_WRITE_BACK_FULL              = 7'h1B,
        CHI_REQ_WRITE_NO_SNP_PTL             = 7'h1C,
        CHI_REQ_WRITE_NO_SNP_FULL            = 7'h1D,
        CHI_REQ_WRITE_UNIQUE_FULL_STASH      = 7'h20,
        CHI_REQ_WRITE_UNIQUE_PTL_STASH       = 7'h21,
        CHI_REQ_STASH_ONCE_SHARED            = 7'h22,
        CHI_REQ_STASH_ONCE_UNIQUE            = 7'h23,
        CHI_REQ_READ_ONCE_CLEAN_INVALID      = 7'h24,
        CHI_REQ_READ_ONCE_MAKE_INVALID       = 7'h25,
        CHI_REQ_READ_NOT_SHARED_DIRTY        = 7'h26,
        CHI_REQ_CLEAN_SHARED_PERSIST         = 7'h27,
        CHI_REQ_ATOMIC_STORE_ADD             = 7'h28,
        CHI_REQ_ATOMIC_STORE_CLR             = 7'h29,
        CHI_REQ_ATOMIC_STORE_EOR             = 7'h2A,
        CHI_REQ_ATOMIC_STORE_SET             = 7'h2B,
        CHI_REQ_ATOMIC_STORE_SMAX            = 7'h2C,
        CHI_REQ_ATOMIC_STORE_SMIN            = 7'h2D,
        CHI_REQ_ATOMIC_STORE_UMAX            = 7'h2E,
        CHI_REQ_ATOMIC_STORE_UMIN            = 7'h2F,
        CHI_REQ_ATOMIC_LOAD_ADD              = 7'h30,
        CHI_REQ_ATOMIC_LOAD_CLR              = 7'h31,
        CHI_REQ_ATOMIC_LOAD_EOR              = 7'h32,
        CHI_REQ_ATOMIC_LOAD_SET              = 7'h33,
        CHI_REQ_ATOMIC_LOAD_SMAX             = 7'h34,
        CHI_REQ_ATOMIC_LOAD_SMIN             = 7'h35,
        CHI_REQ_ATOMIC_LOAD_UMAX             = 7'h36,
        CHI_REQ_ATOMIC_LOAD_UMIN             = 7'h37,
        CHI_REQ_ATOMIC_SWAP                  = 7'h38,
        CHI_REQ_ATOMIC_COMPARE               = 7'h39,
        CHI_REQ_PREFETCH_TGT                 = 7'h3A,
        // Opcode[6] = 1
        CHI_REQ_MAKE_READ_UNIQUE             = 7'h41,
        CHI_REQ_WRITE_EVICT_OR_EVICT         = 7'h42,
        CHI_REQ_WRITE_UNIQUE_ZERO            = 7'h43,
        CHI_REQ_WRITE_NO_SNP_ZERO            = 7'h44,
        CHI_REQ_STASH_ONCE_SEP_SHARED        = 7'h47,
        CHI_REQ_STASH_ONCE_SEP_UNIQUE        = 7'h48,
        CHI_REQ_READ_PREFER_UNIQUE           = 7'h4C,
        CHI_REQ_CLEAN_INVALID_POPA           = 7'h4D,
        CHI_REQ_WRITE_NO_SNP_DEF             = 7'h4E,
        CHI_REQ_WRITE_NO_SNP_FULL_CLEAN_SH   = 7'h50,
        CHI_REQ_WRITE_NO_SNP_FULL_CLEAN_INV  = 7'h51,
        CHI_REQ_WRITE_NO_SNP_FULL_CLEAN_SH_PER_SEP = 7'h52,
        CHI_REQ_WRITE_UNIQUE_FULL_CLEAN_SH   = 7'h54,
        CHI_REQ_WRITE_UNIQUE_FULL_CLEAN_SH_PER_SEP = 7'h56,
        CHI_REQ_WRITE_UNIQUE_FULL_CLEAN_INV_STRG   = 7'h57,
        CHI_REQ_WRITE_BACK_FULL_CLEAN_SH     = 7'h58,
        CHI_REQ_WRITE_BACK_FULL_CLEAN_INV    = 7'h59,
        CHI_REQ_WRITE_BACK_FULL_CLEAN_SH_PER_SEP   = 7'h5A,
        CHI_REQ_WRITE_BACK_FULL_CLEAN_INV_STRG     = 7'h5B,
        CHI_REQ_WRITE_CLEAN_FULL_CLEAN_SH    = 7'h5C,
        CHI_REQ_WRITE_CLEAN_FULL_CLEAN_SH_PER_SEP  = 7'h5E,
        CHI_REQ_WRITE_NO_SNP_PTL_CLEAN_SH    = 7'h60,
        CHI_REQ_WRITE_NO_SNP_PTL_CLEAN_INV   = 7'h61,
        CHI_REQ_WRITE_NO_SNP_PTL_CLEAN_SH_PER_SEP  = 7'h62,
        CHI_REQ_WRITE_UNIQUE_PTL_CLEAN_SH    = 7'h64,
        CHI_REQ_WRITE_UNIQUE_PTL_CLEAN_SH_PER_SEP  = 7'h66,
        CHI_REQ_WRITE_NO_SNP_PTL_CLEAN_INV_POPA    = 7'h70,
        CHI_REQ_WRITE_NO_SNP_FULL_CLEAN_INV_POPA   = 7'h71,
        CHI_REQ_WRITE_NO_SNP_FULL_CLEAN_INV_STRG   = 7'h72,
        CHI_REQ_WRITE_BACK_FULL_CLEAN_INV_POPA     = 7'h79
    } chi_req_opcode_e;

    // RSP opcodes (B13.10.18.2, Table B13.14). 5 bits.
    typedef enum `CHI_LOGIC [4:0] {
        CHI_RSP_LCRD_RETURN     = 5'h00,
        CHI_RSP_SNP_RESP        = 5'h01,
        CHI_RSP_COMP_ACK        = 5'h02,
        CHI_RSP_RETRY_ACK       = 5'h03,
        CHI_RSP_COMP            = 5'h04,
        CHI_RSP_COMP_DBID_RESP  = 5'h05,
        CHI_RSP_DBID_RESP       = 5'h06,
        CHI_RSP_PCRD_GRANT      = 5'h07,
        CHI_RSP_READ_RECEIPT    = 5'h08,
        CHI_RSP_SNP_RESP_FWDED  = 5'h09,
        CHI_RSP_TAG_MATCH       = 5'h0A,
        CHI_RSP_RESP_SEP_DATA   = 5'h0B,
        CHI_RSP_PERSIST         = 5'h0C,
        CHI_RSP_COMP_PERSIST    = 5'h0D,
        CHI_RSP_DBID_RESP_ORD   = 5'h0E,
        CHI_RSP_STASH_DONE      = 5'h10,
        CHI_RSP_COMP_STASH_DONE = 5'h11,
        CHI_RSP_COMP_CMO        = 5'h14
    } chi_rsp_opcode_e;

    // SNP opcodes (B13.10.18.3, Table B13.15). 5 bits.
    typedef enum `CHI_LOGIC [4:0] {
        CHI_SNP_LCRD_RETURN          = 5'h00,
        CHI_SNP_SHARED               = 5'h01,
        CHI_SNP_CLEAN                = 5'h02,
        CHI_SNP_ONCE                 = 5'h03,
        CHI_SNP_NOT_SHARED_DIRTY     = 5'h04,
        CHI_SNP_UNIQUE_STASH         = 5'h05,
        CHI_SNP_MAKE_INVALID_STASH   = 5'h06,
        CHI_SNP_UNIQUE               = 5'h07,
        CHI_SNP_CLEAN_SHARED         = 5'h08,
        CHI_SNP_CLEAN_INVALID        = 5'h09,
        CHI_SNP_MAKE_INVALID         = 5'h0A,
        CHI_SNP_STASH_UNIQUE         = 5'h0B,
        CHI_SNP_STASH_SHARED         = 5'h0C,
        CHI_SNP_DVM_OP               = 5'h0D,
        CHI_SNP_QUERY                = 5'h10,
        CHI_SNP_SHARED_FWD           = 5'h11,
        CHI_SNP_CLEAN_FWD            = 5'h12,
        CHI_SNP_ONCE_FWD             = 5'h13,
        CHI_SNP_NOT_SHARED_DIRTY_FWD = 5'h14,
        CHI_SNP_PREFER_UNIQUE        = 5'h15,
        CHI_SNP_PREFER_UNIQUE_FWD    = 5'h16,
        CHI_SNP_UNIQUE_FWD           = 5'h17
    } chi_snp_opcode_e;

    // DAT opcodes (B13.10.18.4, Table B13.16). 4 bits.
    typedef enum `CHI_LOGIC [3:0] {
        CHI_DAT_LCRD_RETURN                     = 4'h0,
        CHI_DAT_SNP_RESP_DATA                   = 4'h1,
        CHI_DAT_COPY_BACK_WRITE_DATA            = 4'h2,
        CHI_DAT_NON_COPY_BACK_WRITE_DATA        = 4'h3,
        CHI_DAT_COMP_DATA                       = 4'h4,
        CHI_DAT_SNP_RESP_DATA_PTL               = 4'h5,
        CHI_DAT_SNP_RESP_DATA_FWDED             = 4'h6,
        CHI_DAT_WRITE_DATA_CANCEL               = 4'h7,
        CHI_DAT_DATA_SEP_RESP                   = 4'hB,
        CHI_DAT_NON_COPY_BACK_WRITE_DATA_COMP_ACK = 4'hC
    } chi_dat_opcode_e;

    // ------------------------------------------------------------------
    // Field encodings
    // ------------------------------------------------------------------
    // RespErr (B13.10.45, Table B13.33)
    typedef enum `CHI_LOGIC [1:0] {
        CHI_RESPERR_OK    = 2'b00,
        CHI_RESPERR_EXOK  = 2'b01,
        CHI_RESPERR_DERR  = 2'b10,
        CHI_RESPERR_NDERR = 2'b11
    } chi_resperr_e;

    // Resp (B13.10.46, Table B13.35). The encoding is message-dependent, so
    // Resp is a plain 3-bit field; these are the named values. Snoop
    // responses use the full set; Comp/CompData use I/SC/UC/UD_PD/SD_PD.
    localparam logic [2:0] CHI_RESP_I     = 3'b000;
    localparam logic [2:0] CHI_RESP_SC    = 3'b001;
    localparam logic [2:0] CHI_RESP_UC    = 3'b010;   // snoop resp: UC or UD
    localparam logic [2:0] CHI_RESP_UD    = 3'b010;
    localparam logic [2:0] CHI_RESP_SD    = 3'b011;   // snoop resp only
    localparam logic [2:0] CHI_RESP_I_PD  = 3'b100;   // snoop resp only
    localparam logic [2:0] CHI_RESP_SC_PD = 3'b101;   // snoop resp only
    localparam logic [2:0] CHI_RESP_UC_PD = 3'b110;   // snoop resp only
    localparam logic [2:0] CHI_RESP_UD_PD = 3'b110;   // Comp/WriteData/CompAck
    localparam logic [2:0] CHI_RESP_SD_PD = 3'b111;   // Comp/WriteData/CompAck

    // Order (B13.10.26)
    typedef enum `CHI_LOGIC [1:0] {
        CHI_ORDER_NONE      = 2'b00,
        CHI_ORDER_REQ_ACCEPTED = 2'b01,
        CHI_ORDER_REQ       = 2'b10,   // Request Order, or OWO
        CHI_ORDER_ENDPOINT  = 2'b11
    } chi_order_e;

    // TagOp (B13.10.38)
    typedef enum `CHI_LOGIC [1:0] {
        CHI_TAGOP_INVALID  = 2'b00,
        CHI_TAGOP_TRANSFER = 2'b01,
        CHI_TAGOP_UPDATE   = 2'b10,
        CHI_TAGOP_MATCH    = 2'b11
    } chi_tagop_e;

    // MemAttr bits (B13.10.22, Table B13.18)
    localparam int CHI_MEMATTR_EWA       = 0;
    localparam int CHI_MEMATTR_DEVICE    = 1;
    localparam int CHI_MEMATTR_CACHEABLE = 2;
    localparam int CHI_MEMATTR_ALLOCATE  = 3;

    // Size (B13.10.21): bytes = 1 << size, size 0..6.
    typedef `CHI_LOGIC [2:0] chi_size_t;

    // ------------------------------------------------------------------
    // REQ flit (B13.9.1, Table B13.6), class-level form
    // ------------------------------------------------------------------
    // ReturnNID / StashNID / {MBZ, DataTarget}
    typedef union packed {
        chi_nodeid_t return_nid;
        chi_nodeid_t stash_nid;
        chi_nodeid_t data_target;     // DataTarget[6:0]; upper bits MBZ
    } chi_req_return_nid_u;

    // StashNIDValid / Endian / Deep / PrefetchTgtHint
    typedef union packed {
        logic stash_nid_valid;
        logic endian;
        logic deep;
        logic prefetch_tgt_hint;
    } chi_req_flag1_u;

    // ReturnTxnID / {MBZ, StashLPIDValid, StashLPID}
    typedef struct packed {
        logic [5:0] mbz;
        logic       stash_lpid_valid;
        logic [4:0] stash_lpid;
    } chi_stash_lpid_t;

    typedef union packed {
        chi_txnid_t      return_txn_id;
        chi_stash_lpid_t stash;
    } chi_req_return_txnid_u;

    // {MBZ, Size} when MultiReq=0; NumReq when MultiReq=1 (B13.10.65)
    typedef struct packed {
        logic [2:0] mbz;
        chi_size_t  size;
    } chi_req_size_t;

    typedef union packed {
        chi_req_size_t s;
        logic [5:0]    num_req;
    } chi_req_size_u;

    // SnpAttr / DoDWT
    typedef union packed {
        logic snp_attr;
        logic do_dwt;
    } chi_req_snpattr_u;

    // PGroupID / StashGroupID / TagGroupID / {MBZ, LPID}
    typedef struct packed {
        logic [2:0] mbz;
        logic [4:0] lpid;
    } chi_req_lpid_t;

    typedef union packed {
        logic [7:0]    pgroup_id;
        logic [7:0]    stash_group_id;
        logic [7:0]    tag_group_id;
        chi_req_lpid_t l;
    } chi_req_group_u;

    // Excl / SnoopMe / CAH
    typedef union packed {
        logic excl;
        logic snoop_me;
        logic cah;
    } chi_req_excl_u;

    // MECID / StreamID (common field, B13.9.1)
    typedef union packed {
        logic [15:0] mecid;
        logic [15:0] stream_id;
    } chi_req_mecid_u;

    typedef struct packed {
        logic [3:0]            qos;
        chi_nodeid_t           tgt_id;
        chi_nodeid_t           src_id;
        chi_txnid_t            txn_id;
        chi_req_return_nid_u   rnid;
        chi_req_flag1_u        flag1;
        chi_req_return_txnid_u rtxn;
        chi_req_opcode_e       opcode;
        logic                  multi_req;
        chi_req_size_u         sz;
        chi_addr_t             addr;
        logic [2:0]            pas;
        logic                  likely_shared;
        logic                  allow_retry;
        chi_order_e            order;
        logic [3:0]            pcrd_type;
        logic [3:0]            mem_attr;
        chi_req_snpattr_u      sattr;
        chi_req_group_u        grp;
        chi_req_excl_u         ex;
        logic                  exp_comp_ack;
        chi_tagop_e            tag_op;
        logic                  trace_tag;
        logic [CHI_MPAM_W_MAX-1:0] mpam;
        logic [3:0]            pbha;
        chi_req_mecid_u        mec;
        logic                  sec_sid1;
        logic [CHI_RSVDC_W_MAX-1:0] rsvdc;
    } chi_req_flit_t;

    // ------------------------------------------------------------------
    // RSP flit (B13.9.2, Table B13.7)
    // ------------------------------------------------------------------
    // FwdState / {MBZ, DataPull}
    typedef union packed {
        logic [2:0] fwd_state;
        logic [2:0] data_pull;     // DataPull in bit 0; upper bits MBZ
    } chi_rsp_fwd_u;

    // DBID / {MBZ, PGroupID} / {MBZ, StashGroupID} / {MBZ, TagGroupID}
    typedef union packed {
        chi_txnid_t dbid;
        chi_txnid_t pgroup_id;     // PGroupID[7:0]; upper bits MBZ
        chi_txnid_t stash_group_id;
        chi_txnid_t tag_group_id;
    } chi_rsp_dbid_u;

    typedef struct packed {
        logic [3:0]      qos;
        chi_nodeid_t     tgt_id;
        chi_nodeid_t     src_id;
        chi_txnid_t      txn_id;
        chi_rsp_opcode_e opcode;
        chi_resperr_e    resp_err;
        logic [2:0]      resp;
        chi_rsp_fwd_u    fwd;
        logic [2:0]      cbusy;
        chi_rsp_dbid_u   db;
        logic [3:0]      pcrd_type;
        chi_tagop_e      tag_op;
        logic            trace_tag;
        logic [5:0]      cache_line_id;
    } chi_rsp_flit_t;

    // ------------------------------------------------------------------
    // SNP flit (B13.9.3, Table B13.8). Addr is Addr[51:3].
    // ------------------------------------------------------------------
    // FwdNID / {MBZ, PBHA}
    typedef union packed {
        chi_nodeid_t fwd_nid;
        chi_nodeid_t pbha;         // PBHA[3:0]; upper bits MBZ
    } chi_snp_fwd_nid_u;

    // FwdTxnID / {MBZ, StashLPIDValid, StashLPID} / {MBZ, VMIDExt}
    typedef union packed {
        chi_txnid_t      fwd_txn_id;
        chi_stash_lpid_t stash;
        chi_txnid_t      vmid_ext;  // VMIDExt[7:0]; upper bits MBZ
    } chi_snp_fwd_txnid_u;

    typedef struct packed {
        logic [3:0]          qos;
        chi_nodeid_t         src_id;
        chi_txnid_t          txn_id;
        chi_snp_fwd_nid_u    fnid;
        chi_snp_fwd_txnid_u  ftxn;
        chi_snp_opcode_e     opcode;
        logic [CHI_ADDR_W_MAX-4:0] addr;   // Addr[51:3]
        logic [2:0]          pas;
        logic                do_not_go_to_sd;
        logic                ret_to_src;
        logic                trace_tag;
        logic [CHI_MPAM_W_MAX-1:0] mpam;
        logic [15:0]         mecid;
    } chi_snp_flit_t;

    // ------------------------------------------------------------------
    // DAT flit (B13.9.4, Table B13.9)
    // ------------------------------------------------------------------
    typedef struct packed {
        logic [9:0] mbz;
        logic       mismatched_mecid;
        logic [3:0] pbha;
    } chi_dat_pbha_t;

    // HomeNID / {MBZ, MismatchedMECID, PBHA} -- 16 bits at max NodeID width
    typedef union packed {
        chi_nodeid_t   home_nid;
        logic [15:0]   raw;
    } chi_dat_home_nid_u;

    // DataSource / {MBZ, FwdState}
    typedef union packed {
        logic [7:0] data_source;
        logic [7:0] fwd_state;     // FwdState[2:0]; upper bits MBZ
    } chi_dat_source_u;

    typedef struct packed {
        logic [3:0]          qos;
        chi_nodeid_t         tgt_id;
        chi_nodeid_t         src_id;
        chi_txnid_t          txn_id;
        chi_dat_home_nid_u   hnid;
        chi_dat_opcode_e     opcode;
        chi_resperr_e        resp_err;
        logic [2:0]          resp;
        chi_dat_source_u     src;
        logic                data_pull;
        logic [2:0]          cbusy;
        logic [15:0]         mecid;
        chi_txnid_t          dbid;          // wire field is {4'b0, DBID}
        logic [1:0]          ccid;
        logic [1:0]          data_id;
        logic [5:0]          cache_line_id;
        chi_tagop_e          tag_op;
        logic [CHI_DATA_W_MAX/32-1:0]  tag;
        logic [CHI_DATA_W_MAX/128-1:0] tu;
        logic                trace_tag;
        logic                cah;
        logic [1:0]          num_dat;
        logic                replicate;
        logic [CHI_RSVDC_W_MAX-1:0] rsvdc;
        logic [CHI_BE_W_MAX-1:0]    be;
        logic [CHI_DATA_W_MAX-1:0]  data;
        logic [CHI_DATA_W_MAX/8-1:0]  data_check;
        logic [CHI_DATA_W_MAX/64-1:0] poison;
    } chi_dat_flit_t;

    // ------------------------------------------------------------------
    // Channels and helpers
    // ------------------------------------------------------------------
    typedef enum `CHI_LOGIC [1:0] {
        CHI_CH_REQ = 2'd0,
        CHI_CH_RSP = 2'd1,
        CHI_CH_SNP = 2'd2,
        CHI_CH_DAT = 2'd3
    } chi_channel_e;

    // Bytes of a request (MultiReq=0). B13.10.21.
    function automatic int unsigned chi_size_bytes(chi_size_t size);
        return 1 << size;
    endfunction

    // Is this REQ opcode one of the atomics (Table B13.13 ranges)?
    function automatic bit chi_req_is_atomic(chi_req_opcode_e op);
        return (op >= CHI_REQ_ATOMIC_STORE_ADD && op <= CHI_REQ_ATOMIC_COMPARE);
    endfunction

    // Link-flit (credit return) opcodes are opcode 0 on every channel. They
    // never cross L1 (design §2).
    function automatic bit chi_req_is_lcrd(chi_req_opcode_e op); return op == CHI_REQ_LCRD_RETURN; endfunction
    function automatic bit chi_rsp_is_lcrd(chi_rsp_opcode_e op); return op == CHI_RSP_LCRD_RETURN; endfunction
    function automatic bit chi_snp_is_lcrd(chi_snp_opcode_e op); return op == CHI_SNP_LCRD_RETURN; endfunction
    function automatic bit chi_dat_is_lcrd(chi_dat_opcode_e op); return op == CHI_DAT_LCRD_RETURN; endfunction

    // Worst of two RespErr values for aggregation: NDERR > DERR > EXOK/OK (B9).
    function automatic chi_resperr_e chi_resperr_worst(chi_resperr_e a, chi_resperr_e b);
        if (a == CHI_RESPERR_NDERR || b == CHI_RESPERR_NDERR) return CHI_RESPERR_NDERR;
        if (a == CHI_RESPERR_DERR  || b == CHI_RESPERR_DERR)  return CHI_RESPERR_DERR;
        return (a == CHI_RESPERR_EXOK) ? a : b;
    endfunction

    // ------------------------------------------------------------------
    // Link parameters (B16) and wire-format widths (B13.9). The cores and
    // transactor wrappers are parameterized by one chi_link_param_t; the
    // class layer carries the same values in chi_link_cfg.
    // ------------------------------------------------------------------
    typedef struct packed {
        int unsigned node_id_w;     // NodeID_Width, 7..16
        int unsigned addr_w;        // Req_Addr_Width, 44..52
        int unsigned data_w;        // Data_Width, 128/256/512
        int unsigned req_rsvdc_w;   // Req_RSVDC_Width
        int unsigned dat_rsvdc_w;   // Dat_RSVDC_Width
        int unsigned mpam_w;        // 0, 12 or 15
        int unsigned mecid_w;       // 0 or 16
        int unsigned stream_id_w;   // 0 or 16
        bit          pbha;          // PBHA_Support
        bit          sec_sid1;      // SecSID1 present
        bit          data_check;    // Data_Check
        bit          poison;        // Data_Poison
    } chi_link_param_t;

    localparam chi_link_param_t CHI_LINK_PARAM_DEFAULT = '{
        node_id_w: 7, addr_w: 48, data_w: 256,
        req_rsvdc_w: 0, dat_rsvdc_w: 0, mpam_w: 0, mecid_w: 0, stream_id_w: 0,
        pbha: 1'b0, sec_sid1: 1'b0, data_check: 1'b0, poison: 1'b0};

    // Widest wire flit of any configuration (DAT at 512-bit data is 818).
    localparam int CHI_WIRE_W_MAX = 1024;

    function automatic int chi_max(int a, int b); return (a > b) ? a : b; endfunction

    // Each width function takes the whole parameter set and reads only the
    // fields its flit depends on.
    /* verilator lint_off UNUSEDSIGNAL */

    // Table B13.6: 93 + 3*(N-7) + RAW + Y + M + PB + S + Max(E,R)
    function automatic int chi_req_flit_w(chi_link_param_t p);
        return 4 + 3*p.node_id_w + 12 + 1 + 12 + 7 + 1 + 6 + p.addr_w + 3 + 1 + 1 + 2
             + 4 + 4 + 1 + 8 + 1 + 1 + 2 + 1 + p.mpam_w + (p.pbha ? 4 : 0)
             + chi_max(p.mecid_w, p.stream_id_w) + (p.sec_sid1 ? 1 : 0) + p.req_rsvdc_w;
    endfunction
    // Table B13.7
    function automatic int chi_rsp_flit_w(chi_link_param_t p);
        return 4 + 2*p.node_id_w + 12 + 5 + 2 + 3 + 3 + 3 + 12 + 4 + 2 + 1 + 6;
    endfunction
    // Table B13.8
    function automatic int chi_snp_flit_w(chi_link_param_t p);
        return 4 + 2*p.node_id_w + 12 + 12 + 5 + (p.addr_w - 3) + 3 + 1 + 1 + 1
             + p.mpam_w + p.mecid_w;
    endfunction
    // Table B13.9
    function automatic int chi_dat_flit_w(chi_link_param_t p);
        return 4 + 3*p.node_id_w + 12 + 4 + 2 + 3 + 8 + 1 + 3 + p.mecid_w + 16 + 2 + 2
             + 6 + 2 + p.data_w/32 + p.data_w/128 + 1 + 1 + 2 + 1 + p.dat_rsvdc_w
             + p.data_w/8 + p.data_w + (p.data_check ? p.data_w/8 : 0)
             + (p.poison ? p.data_w/64 : 0);
    endfunction

    // Opcode field position in each wire flit (LCrdReturn detection in L0).
    function automatic int chi_req_opc_lsb(chi_link_param_t p); return 29 + 3*p.node_id_w; endfunction
    function automatic int chi_rsp_opc_lsb(chi_link_param_t p); return 16 + 2*p.node_id_w; endfunction
    function automatic int chi_snp_opc_lsb(chi_link_param_t p); return 28 + 2*p.node_id_w; endfunction
    function automatic int chi_dat_opc_lsb(chi_link_param_t p); return 16 + 3*p.node_id_w; endfunction
    /* verilator lint_on UNUSEDSIGNAL */
    localparam int CHI_REQ_OPC_W = 7;
    localparam int CHI_RSP_OPC_W = 5;
    localparam int CHI_SNP_OPC_W = 5;
    localparam int CHI_DAT_OPC_W = 4;

    /* verilator lint_on UNUSEDPARAM */
endpackage
