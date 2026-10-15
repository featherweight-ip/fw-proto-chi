// L2: one CHI transaction per call (design §5.2), and the helpers every L2
// component shares -- opcode classes, data packetization (B2.9.4), and a
// memory model that answers transactions.

// A transaction as its requester sees it. Data and BE are LINE-positioned:
// byte k of the 64-byte line containing addr is data[8k +: 8].
typedef struct {
    chi_req_opcode_e opcode;
    chi_addr_t       addr;
    chi_size_t       size;            // bytes = 1 << size (MultiReq not used)
    logic [2:0]      pas;
    logic [3:0]      mem_attr;
    bit              snp_attr;
    chi_order_e      order;
    bit              exp_comp_ack;
    logic [3:0]      qos;
    logic [511:0]    data;            // writes
    logic [63:0]     be;              // writes: window bytes to update
    logic [7:0]      poison;          // writes: per 8-byte chunk of the line (B9.2.1)
    bit              cancel;          // writes: send WriteDataCancel instead of data
    // RN-F (chi_rnf_adapter; design §5.2):
    logic [2:0]      cb_resp;         // CopyBacks: the data's Resp (Resp I: every byte disabled)
    bit              defer_ack;       // return before the CompAck; the caller sends it (comp_ack())
    bit              defer_cb;        // CopyBacks: return at CompDBIDResp; the caller sends the
                                      // data (cb_data()), with the Resp its line is in by then
} chi_xact_req_t;

typedef struct {
    logic [511:0]    data;            // reads: the line, valid within the window
    logic [7:0]      poison;          // reads: per 8-byte chunk of the line
    logic [2:0]      resp;            // final Resp of the completion
    chi_resperr_e    resp_err;        // worst RespErr seen (B9)
    int unsigned     n_retries;       // how many RetryAcks it took
    // Where the requester's last message goes (CompAck, or a CopyBack's
    // data): the node and the TxnID (a DBID). With defer_ack / defer_cb the
    // transaction keeps its TxnID (txn_id) until comp_ack() / cb_data().
    chi_nodeid_t     ack_tgt;
    chi_txnid_t      ack_txn;
    chi_txnid_t      txn_id;
} chi_xact_rsp_t;

// Empty values ('{default: '0} is not legal for the enum members).
function automatic chi_xact_req_t chi_xact_req_init();
    chi_xact_req_t r;
    r.opcode = CHI_REQ_READ_NO_SNP;  r.addr = '0;  r.size = '0;  r.pas = '0;
    r.mem_attr = '0;  r.snp_attr = 0;  r.order = CHI_ORDER_NONE;
    r.exp_comp_ack = 0;  r.qos = '0;  r.data = '0;  r.be = '0;
    r.poison = '0;  r.cancel = 0;  r.cb_resp = '0;  r.defer_ack = 0;  r.defer_cb = 0;
    return r;
endfunction

function automatic chi_xact_rsp_t chi_xact_rsp_init();
    chi_xact_rsp_t r;
    r.data = '0;  r.poison = '0;  r.resp = '0;  r.resp_err = CHI_RESPERR_OK;  r.n_retries = 0;
    r.ack_tgt = '0;  r.ack_txn = '0;  r.txn_id = '0;
    return r;
endfunction

// Shared by both roles (design decision 3): a requester-side adapter
// PROVIDES it to callers; a memory or target model PROVIDES it to a
// completer-side adapter. Outputs first.
interface class chi_xact_if;
    pure virtual task xact(output chi_xact_rsp_t rsp, input chi_xact_req_t req);
endclass

// ---- opcode classes (the subset P2 implements) ------------------------------
function automatic bit chi_is_read(chi_req_opcode_e op);
    return op inside {CHI_REQ_READ_NO_SNP, CHI_REQ_READ_ONCE};
endfunction

function automatic bit chi_is_write(chi_req_opcode_e op);
    return op inside {CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_NO_SNP_PTL,
                      CHI_REQ_WRITE_UNIQUE_FULL, CHI_REQ_WRITE_UNIQUE_PTL};
endfunction

// The coherent requests only a caching requester (an RN-F) sends, or that
// carry no data (K.07, design §5.2).
function automatic bit chi_is_coh_read(chi_req_opcode_e op);
    return op inside {CHI_REQ_READ_SHARED, CHI_REQ_READ_CLEAN, CHI_REQ_READ_UNIQUE};
endfunction

function automatic bit chi_is_dataless(chi_req_opcode_e op);
    return op inside {CHI_REQ_CLEAN_UNIQUE, CHI_REQ_MAKE_UNIQUE, CHI_REQ_EVICT,
                      CHI_REQ_CLEAN_SHARED, CHI_REQ_CLEAN_INVALID, CHI_REQ_MAKE_INVALID};
endfunction

function automatic bit chi_is_copyback(chi_req_opcode_e op);
    return op inside {CHI_REQ_WRITE_BACK_FULL, CHI_REQ_WRITE_CLEAN_FULL, CHI_REQ_WRITE_EVICT_FULL};
endfunction

function automatic bit chi_is_full_write(chi_req_opcode_e op);
    return op inside {CHI_REQ_WRITE_NO_SNP_FULL, CHI_REQ_WRITE_UNIQUE_FULL};
endfunction

// ---- snoops (RN-F; design §5.2, K.07) ----------------------------------------
// A snoop as an RN-F's user sees it: the line, what it asks, and who asks.
typedef struct {
    chi_snp_opcode_e opcode;
    chi_addr_t       addr;            // the line (the snoop's Addr[51:3], line-aligned)
    bit              ret_to_src;
    bit              dngsd;           // DoNotGoToSD
    chi_nodeid_t     src_id;          // the Home
    chi_txnid_t      txn_id;
} chi_snp_req_t;

// The user's answer: the line's state when it answered (from) and after it
// (fin), and the response. The adapter checks (from, response, fin) against
// the B4.8 snoopee relation (chi_coh_snp_ok) before it sends anything.
typedef struct {
    chi_cstate_e     from;
    chi_cstate_e     fin;
    bit              data;            // SnpRespData (else SnpResp)
    logic [2:0]      resp;
    logic [511:0]    line;            // with data: the line
} chi_snp_result_t;

// What an RN-F's user provides to the RN-F adapter (chi_rnf_adapter.snp).
// snoop() is called as each snoop arrives, in a process of its own, and may
// block: the B4.11.1 hazards (a snoop to a line whose read data has partly
// arrived waits until it has all arrived) are the user's, who knows the
// line. read_data_first() says that a read of addr's line has its first
// data packet in.
interface class chi_snp_handler_if;
    pure virtual task snoop(output chi_snp_result_t res, input chi_snp_req_t req);
    pure virtual function void read_data_first(chi_addr_t addr, chi_txnid_t txn_id);
endclass

// ---- data packetization (B2.9.4) --------------------------------------------
// The DataIDs a transaction of (addr, size) uses on a data_w-bit link, in
// ascending order. Up to 16 bytes is one packet; otherwise one packet per
// data_w/8 bytes of the Size-aligned window. DataID is in 16-byte units.
function automatic void chi_data_ids(ref logic [1:0] ids[$], input chi_addr_t addr,
                                     input chi_size_t size, input int unsigned data_w);
    int unsigned bytes = 1 << size;
    int unsigned beat  = data_w / 8;
    int unsigned base  = addr[5:0] & ~(bytes - 1);          // window start in the line
    ids.delete();
    if (bytes <= beat) begin
        ids.push_back(2'((base & ~(beat - 1)) / 16));
    end else begin
        for (int unsigned o = base; o < base + bytes; o += beat)
            ids.push_back(2'(o / 16));
    end
endfunction

// The bytes of the line a packet with this DataID carries (B2.9.4 Table B2.16).
function automatic int unsigned chi_beat_offset(logic [1:0] data_id);
    return 16 * data_id;
endfunction

// Window mask: 1 for each line byte inside the Size-aligned window of addr.
function automatic logic [63:0] chi_window_be(chi_addr_t addr, chi_size_t size);
    int unsigned bytes = 1 << size;
    int unsigned base  = addr[5:0] & ~(bytes - 1);
    logic [63:0] m = '0;
    for (int unsigned i = 0; i < bytes; i++) m[base + i] = 1'b1;
    return m;
endfunction

// Put/take one packet's worth of a line. A packet carries its bytes at their
// natural positions (B2.9.4).
function automatic void chi_beat_from_line(ref chi_dat_flit_t f, input logic [511:0] line,
                                           input logic [63:0] be, input int unsigned data_w);
    int unsigned off = chi_beat_offset(f.data_id);
    f.data = '0;
    f.be   = '0;
    for (int unsigned i = 0; i < data_w / 8; i++) begin
        f.data[8*i +: 8] = line[8*(off + i) +: 8];
        f.be[i]          = be[off + i];
    end
endfunction

function automatic void chi_line_from_beat(ref logic [511:0] line, ref logic [63:0] be,
                                           input chi_dat_flit_t f, input int unsigned data_w,
                                           input bit use_be);
    int unsigned off = chi_beat_offset(f.data_id);
    for (int unsigned i = 0; i < data_w / 8; i++) begin
        if (!use_be || f.be[i]) begin
            line[8*(off + i) +: 8] = f.data[8*i +: 8];
            be[off + i]            = 1'b1;
        end
    end
endfunction

// Poison travels per 8-byte chunk (B9.2.1): a packet's Poison bit i covers
// line bytes off+8i .. off+8i+7.
function automatic void chi_poison_to_beat(ref chi_dat_flit_t f, input logic [7:0] poison,
                                           input int unsigned data_w);
    int unsigned c0 = chi_beat_offset(f.data_id) / 8;
    f.poison = '0;
    for (int unsigned i = 0; i < data_w / 64; i++) f.poison[i] = poison[c0 + i];
endfunction

function automatic void chi_poison_from_beat(ref logic [7:0] poison, input chi_dat_flit_t f,
                                             input int unsigned data_w);
    int unsigned c0 = chi_beat_offset(f.data_id) / 8;
    for (int unsigned i = 0; i < data_w / 64; i++) poison[c0 + i] = f.poison[i];
endfunction

// A transaction-ID pool: blocking allocate, free. Deterministic whatever the
// order in which processes call it within one time step (design §3.2 of
// fw-ic-chi, which runs these L2 classes as design components):
//   * alloc() hands out the LOWEST free ID, so which ID a transaction gets
//     never depends on the order in which earlier ones were freed;
//   * an ID freed at time t is free only AFTER t, so an allocation and a
//     release in the same time step -- a new request and the last message of
//     an old one, arriving on two channels at once -- give the same result in
//     either order.
class chi_id_pool;
    local int unsigned m_free[$];          // ascending
    local int unsigned m_pend[$];          // freed in the current time step...
    local realtime     m_pend_t;           // ...which is this one
    local int unsigned m_n_ev;             // bumps on every free

    function new(int unsigned n, int unsigned first = 0);
        for (int unsigned i = 0; i < n; i++) m_free.push_back(first + i);
    endfunction

    local function void insert_free(int unsigned id);
        int unsigned i = 0;
        while (i < m_free.size() && m_free[i] < id) i++;
        m_free.insert(i, id);
    endfunction

    // IDs freed in an earlier time step join the free list.
    local function void settle();
        if (m_pend.size() == 0 || m_pend_t == $realtime) return;
        foreach (m_pend[i]) insert_free(m_pend[i]);
        m_pend.delete();
    endfunction

    task alloc(output chi_txnid_t id);
        settle();
        while (m_free.size() == 0) begin
            if (m_pend.size() != 0) begin
                // Only IDs freed this time step: they are free from the next
                // one. (Rare: the pool is empty.)
                #1;
            end else begin
                int unsigned n = m_n_ev;
                wait (m_n_ev != n);
            end
            settle();
        end
        id = chi_txnid_t'(m_free.pop_front());
    endtask

    // An ID now if one is free (1), else nothing (0); never blocks.
    function bit try_alloc(output chi_txnid_t id);
        settle();
        id = '0;
        if (m_free.size() == 0) return 0;
        id = chi_txnid_t'(m_free.pop_front());
        return 1;
    endfunction

    function void free(chi_txnid_t id);
        settle();
        m_pend.push_back(int'(id));
        m_pend_t = $realtime;
        m_n_ev++;
    endfunction

    function int unsigned n_free(); settle(); return m_free.size() + m_pend.size(); endfunction
endclass

// Per-line hazard ordering for a completer (a Home or an SN): requests to the
// same cache line are served one at a time, in ARRIVAL order. A completer
// that answers Comp (or CompDBIDResp) before a write has reached memory must
// still make that write visible to every later request to the line; holding
// the line until the write lands is the simplest way to guarantee it.
//
// ticket() is called when the request arrives (synchronously, in the inbound
// imp), so tickets follow arrival order; the serving process then waits for
// its turn and unlocks when later requests may overtake it.
class chi_line_lock;
    local int unsigned m_next[chi_addr_t];
    local int unsigned m_serving[chi_addr_t];
    local int unsigned m_n_release;

    static function chi_addr_t line_of(chi_addr_t a);
        return {a[CHI_ADDR_W_MAX-1:6], 6'b0};
    endfunction

    function int unsigned ticket(chi_addr_t a);
        chi_addr_t la = line_of(a);
        if (!m_next.exists(la)) begin
            m_next[la]    = 0;
            m_serving[la] = 0;
        end
        return m_next[la]++;
    endfunction

    task wait_turn(chi_addr_t a, int unsigned t);
        chi_addr_t la = line_of(a);
        while (m_serving[la] != t) begin
            int unsigned n = m_n_release;
            wait (m_n_release != n);
        end
    endtask

    function void unlock(chi_addr_t a);
        m_serving[line_of(a)]++;
        m_n_release++;
    endfunction
endclass

// Inbound messages for one tracked transaction, filled by inbound imps
// (which never block) and drained by the process running the transaction.
class chi_txn_inbox;
    chi_rsp_flit_t rsps[$];
    chi_dat_flit_t dats[$];
    int unsigned   n_ev;     // bumps on every arrival; wait (n_ev != seen)
    function void push_rsp(chi_rsp_flit_t f); rsps.push_back(f); n_ev++; endfunction
    function void push_dat(chi_dat_flit_t f); dats.push_back(f); n_ev++; endfunction
endclass

// A memory that answers chi_xact_if: reads return the line, writes update
// the bytes whose BE is set. Unwritten bytes read as a fixed function of
// their address, so a read-before-write is still checkable.
//
// Faults, for error tests (B9): set_error(addr, e) makes every access to the
// line answer RespErr e; an NDERR write (say, to a location that does not
// exist) changes nothing. Poison is stored per 8-byte chunk with the data
// and returned with it: a chunk is poisoned by a write that poisons it, and
// cleaned only by a write of the whole chunk.
class chi_mem_model extends fw_component implements chi_xact_if;
    fw_export #(chi_xact_if) in;
    logic [511:0] lines[chi_addr_t];
    logic [7:0]   poison[chi_addr_t];
    chi_resperr_e faults[chi_addr_t];
    int unsigned  n_reads, n_writes;

    function new(string name, fw_component parent);
        super.new(name, parent);
        in = new("in", this, this);
    endfunction

    static function chi_addr_t line_of(chi_addr_t a);
        return {a[CHI_ADDR_W_MAX-1:6], 6'b0};
    endfunction

    static function logic [511:0] init_line(chi_addr_t line_addr);
        logic [511:0] l;
        for (int i = 0; i < 64; i++) l[8*i +: 8] = 8'(line_addr[13:6] * 7 + i);
        return l;
    endfunction

    function logic [511:0] peek(chi_addr_t addr);
        chi_addr_t la = line_of(addr);
        return lines.exists(la) ? lines[la] : init_line(la);
    endfunction

    function logic [7:0] peek_poison(chi_addr_t addr);
        chi_addr_t la = line_of(addr);
        return poison.exists(la) ? poison[la] : '0;
    endfunction

    function void set_error(chi_addr_t addr, chi_resperr_e e);
        if (e == CHI_RESPERR_OK) faults.delete(line_of(addr));
        else                     faults[line_of(addr)] = e;
    endfunction

    function chi_resperr_e error_at(chi_addr_t addr);
        chi_addr_t la = line_of(addr);
        return faults.exists(la) ? faults[la] : CHI_RESPERR_OK;
    endfunction

    virtual task xact(output chi_xact_rsp_t rsp, input chi_xact_req_t req);
        chi_addr_t    la = line_of(req.addr);
        logic [511:0] l  = peek(la);
        logic [7:0]   pz = peek_poison(la);
        rsp = chi_xact_rsp_init();
        rsp.resp_err = error_at(la);
        if (chi_is_write(req.opcode)) begin
            if (rsp.resp_err != CHI_RESPERR_NDERR) begin
                for (int i = 0; i < 64; i++) if (req.be[i]) l[8*i +: 8] = req.data[8*i +: 8];
                for (int c = 0; c < 8; c++) begin
                    if (req.be[8*c +: 8] == '1)      pz[c] = req.poison[c];
                    else if (req.be[8*c +: 8] != '0) pz[c] = pz[c] | req.poison[c];
                end
                lines[la]  = l;
                poison[la] = pz;
            end
            n_writes++;
        end else begin
            rsp.data   = l;
            rsp.poison = pz;
            n_reads++;
        end
    endtask
endclass
