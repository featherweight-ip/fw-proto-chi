// Monitoring (design §5.3): one chi_msg per protocol flit that crosses a
// link, published through chi_mon_if. Publishers are the TLM link taps
// (chi_rn_link_tap, chi_sn_link_tap) and the pin-level monitor
// (chi_link_mon_xtor + its bridge); subscribers are the flow checker, trace
// writers and coverage. Link flits (LCrdReturn) are never published.

// Direction on a link, named from the node's side.
typedef enum bit {
    CHI_DIR_UP   = 1'b0,   // node -> interconnect (RN TX, SN TX)
    CHI_DIR_DOWN = 1'b1    // interconnect -> node
} chi_dir_e;

// One observed flit. Exactly one of req/rsp/snp/dat is meaningful, per `ch`.
class chi_msg;
    string         link;
    chi_dir_e      dir;
    chi_channel_e  ch;
    time           t;
    chi_req_flit_t req;
    chi_rsp_flit_t rsp;
    chi_snp_flit_t snp;
    chi_dat_flit_t dat;

    function new(string link = "", chi_dir_e dir = CHI_DIR_UP,
                 chi_channel_e ch = CHI_CH_REQ);
        this.link = link;
        this.dir  = dir;
        this.ch   = ch;
        this.t    = $time;
    endfunction

    function string sprint();
        case (ch)
            CHI_CH_REQ: return $sformatf("%0t %s %s REQ %s txn=%0h addr=%0h", t, link, dir.name(), req.opcode.name(), req.txn_id, req.addr);
            CHI_CH_RSP: return $sformatf("%0t %s %s RSP %s txn=%0h", t, link, dir.name(), rsp.opcode.name(), rsp.txn_id);
            CHI_CH_SNP: return $sformatf("%0t %s %s SNP %s txn=%0h", t, link, dir.name(), snp.opcode.name(), snp.txn_id);
            default:    return $sformatf("%0t %s %s DAT %s txn=%0h id=%0d", t, link, dir.name(), dat.opcode.name(), dat.txn_id, dat.data_id);
        endcase
    endfunction
endclass

// A function: observing never consumes time and never blocks the link.
interface class chi_mon_if;
    pure virtual function void observe(chi_msg m);
endclass

// One-to-many: fw ports bind to a single provider, so a publisher that
// several subscribers want binds to a fanout. (Many publishers into one
// subscriber need nothing: many ports may bind one export.)
class chi_mon_fanout extends fw_component implements chi_mon_if;
    fw_export #(chi_mon_if) in;
    local chi_mon_if        m_subs[$];

    function new(string name, fw_component parent);
        super.new(name, parent);
        in = new("in", this, this);
    endfunction

    // Call in the connect phase with each subscriber's imp.
    function void subscribe(chi_mon_if s);
        m_subs.push_back(s);
    endfunction

    virtual function void observe(chi_msg m);
        foreach (m_subs[i]) m_subs[i].observe(m);
    endfunction
endclass

// A subscriber that keeps everything: for tests and trace dumps.
class chi_mon_recorder extends fw_component implements chi_mon_if;
    fw_export #(chi_mon_if) in;
    chi_msg                 msgs[$];
    bit                     verbose;

    function new(string name, fw_component parent);
        super.new(name, parent);
        in = new("in", this, this);
        verbose = $test$plusargs("chi_mon_trace");
    endfunction

    virtual function void observe(chi_msg m);
        msgs.push_back(m);
        if (verbose) $display("CHI-MON %s", m.sprint());
    endfunction

    // The messages seen on one link, direction and channel, in order.
    function void select(ref chi_msg out[$], input string link, input chi_dir_e dir,
                         input chi_channel_e ch);
        out.delete();
        foreach (msgs[i])
            if (msgs[i].link == link && msgs[i].dir == dir && msgs[i].ch == ch)
                out.push_back(msgs[i]);
    endfunction

    function void clear(); msgs.delete(); endfunction
endclass

// TLM tap for an RN link: put it in the middle of a socket-to-mirror bind.
//   rn.chi.connect(tap.node);  tap.icn.connect(icn.chi);  tap.mon.connect(sub.in);
// Each call is forwarded unchanged and, once the far side has accepted it,
// published. `mon` is an OPTIONAL observation seam: unbound, the tap is a
// plain pass-through.
class chi_rn_link_tap extends fw_component;
    `FW_CHI_RN_MIRROR_IMP(chi_rn_link_tap, node);   // faces the RN's socket
    `FW_CHI_RN_SOCKET_IMP(chi_rn_link_tap, icn);    // faces the interconnect's mirror
    fw_port #(chi_mon_if) mon;
    string                link_name;

    function new(string name, fw_component parent, string link_name = "rn");
        super.new(name, parent);
        this.link_name = link_name;
    endfunction

    function void build();
        node = new(this);
        icn  = new(this);
        mon  = new("mon", this);
    endfunction

    local function void pub(chi_msg m);
        if (mon.is_connected()) mon.t.observe(m);
    endfunction

    task node_req(input chi_req_flit_t f); chi_msg m; icn.t.req(f); m = new(link_name, CHI_DIR_UP, CHI_CH_REQ); m.req = f; pub(m); endtask
    task node_rsp(input chi_rsp_flit_t f); chi_msg m; icn.t.rsp(f); m = new(link_name, CHI_DIR_UP, CHI_CH_RSP); m.rsp = f; pub(m); endtask
    task node_dat(input chi_dat_flit_t f); chi_msg m; icn.t.dat(f); m = new(link_name, CHI_DIR_UP, CHI_CH_DAT); m.dat = f; pub(m); endtask
    task icn_rsp(input chi_rsp_flit_t f);  chi_msg m; node.t.rsp(f); m = new(link_name, CHI_DIR_DOWN, CHI_CH_RSP); m.rsp = f; pub(m); endtask
    task icn_dat(input chi_dat_flit_t f);  chi_msg m; node.t.dat(f); m = new(link_name, CHI_DIR_DOWN, CHI_CH_DAT); m.dat = f; pub(m); endtask
    task icn_snp(input chi_snp_flit_t f);  chi_msg m; node.t.snp(f); m = new(link_name, CHI_DIR_DOWN, CHI_CH_SNP); m.snp = f; pub(m); endtask
endclass

// TLM tap for an SN link (see chi_rn_link_tap).
class chi_sn_link_tap extends fw_component;
    `FW_CHI_SN_MIRROR_IMP(chi_sn_link_tap, node);   // faces the SN's socket
    `FW_CHI_SN_SOCKET_IMP(chi_sn_link_tap, icn);    // faces the home node's mirror
    fw_port #(chi_mon_if) mon;
    string                link_name;

    function new(string name, fw_component parent, string link_name = "sn");
        super.new(name, parent);
        this.link_name = link_name;
    endfunction

    function void build();
        node = new(this);
        icn  = new(this);
        mon  = new("mon", this);
    endfunction

    local function void pub(chi_msg m);
        if (mon.is_connected()) mon.t.observe(m);
    endfunction

    task node_rsp(input chi_rsp_flit_t f); chi_msg m; icn.t.rsp(f); m = new(link_name, CHI_DIR_UP, CHI_CH_RSP); m.rsp = f; pub(m); endtask
    task node_dat(input chi_dat_flit_t f); chi_msg m; icn.t.dat(f); m = new(link_name, CHI_DIR_UP, CHI_CH_DAT); m.dat = f; pub(m); endtask
    task icn_req(input chi_req_flit_t f);  chi_msg m; node.t.req(f); m = new(link_name, CHI_DIR_DOWN, CHI_CH_REQ); m.req = f; pub(m); endtask
    task icn_dat(input chi_dat_flit_t f);  chi_msg m; node.t.dat(f); m = new(link_name, CHI_DIR_DOWN, CHI_CH_DAT); m.dat = f; pub(m); endtask
endclass
