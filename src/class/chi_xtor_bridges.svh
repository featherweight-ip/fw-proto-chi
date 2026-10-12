// Bridges between the class layer and the signal-level transactors (design
// §3.4, §6.2). Each bridge IS the opposite class of the endpoint it serves:
// to an RN's socket, the pins look like an interconnect, so its bridge is a
// mirror; to an interconnect's mirror, the pins look like an RN, so its
// bridge is a socket.
//
// Outbound: each API call packs the flit to wire format and hands it to the
// transactor (vif.send), blocking until the transmit core takes it -- which
// is when the link has a credit for it. Inbound: run() forks ONE process per
// receive channel (vif.recv -> unpack -> t.<ch>()), so a stalled channel
// never holds up another (B13.4.1). Link flits never reach the class side;
// L0 consumes them.
//
// Every bridge's constructor is new(name, parent, vif), as `fw_root_bind_*
// requires. The link configuration comes from the wrapper's parameters
// (vif.p), so the class side and the pins cannot disagree about it.

// Shared plumbing: the virtual interface, the configuration, and the
// per-channel transfer helpers.
class chi_xtor_bridge_util;
    static function chi_link_cfg cfg_of(virtual chi_link_xtor_if vif);
        return chi_link_cfg::from_param(vif.p);
    endfunction
endclass

// RN socket <-> chi_rn_xtor pins. A mirror: provides chi_rn_tx_if.
class chi_rn_xtor_bridge extends chi_rn_mirror_t
        implements chi_rn_tx_if, fw_runnable;
    virtual chi_link_xtor_if vif;
    chi_link_cfg             cfg;

    function new(string name, fw_component parent, virtual chi_link_xtor_if vif);
        super.new(name, parent, this);
        this.vif = vif;
        cfg = chi_xtor_bridge_util::cfg_of(vif);
        parent.add_runnable(this);
    endfunction

    virtual task req(input chi_req_flit_t f); vif.send(CHI_CH_REQ, chi_wire::pack_req(cfg, f)); endtask
    virtual task rsp(input chi_rsp_flit_t f); vif.send(CHI_CH_RSP, chi_wire::pack_rsp(cfg, f)); endtask
    virtual task dat(input chi_dat_flit_t f); vif.send(CHI_CH_DAT, chi_wire::pack_dat(cfg, f)); endtask

    virtual task run();
        fork
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_RSP, w); t.rsp(chi_wire::unpack_rsp(cfg, w)); end
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_DAT, w); t.dat(chi_wire::unpack_dat(cfg, w)); end
            if (vif.has_rx[CHI_CH_SNP])
                forever begin chi_wire::wire_t w; vif.recv(CHI_CH_SNP, w); t.snp(chi_wire::unpack_snp(cfg, w)); end
        join
    endtask
endclass

// Interconnect mirror (RN link) <-> chi_icn_rn_xtor pins. A socket: provides
// chi_rn_rx_if.
class chi_icn_rn_xtor_bridge extends chi_rn_socket_t
        implements chi_rn_rx_if, fw_runnable;
    virtual chi_link_xtor_if vif;
    chi_link_cfg             cfg;

    function new(string name, fw_component parent, virtual chi_link_xtor_if vif);
        super.new(name, parent, this);
        this.vif = vif;
        cfg = chi_xtor_bridge_util::cfg_of(vif);
        parent.add_runnable(this);
    endfunction

    virtual task rsp(input chi_rsp_flit_t f); vif.send(CHI_CH_RSP, chi_wire::pack_rsp(cfg, f)); endtask
    virtual task dat(input chi_dat_flit_t f); vif.send(CHI_CH_DAT, chi_wire::pack_dat(cfg, f)); endtask
    virtual task snp(input chi_snp_flit_t f); vif.send(CHI_CH_SNP, chi_wire::pack_snp(cfg, f)); endtask

    virtual task run();
        fork
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_REQ, w); t.req(chi_wire::unpack_req(cfg, w)); end
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_RSP, w); t.rsp(chi_wire::unpack_rsp(cfg, w)); end
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_DAT, w); t.dat(chi_wire::unpack_dat(cfg, w)); end
        join
    endtask
endclass

// SN socket <-> chi_sn_xtor pins. A mirror: provides chi_sn_tx_if.
class chi_sn_xtor_bridge extends chi_sn_mirror_t
        implements chi_sn_tx_if, fw_runnable;
    virtual chi_link_xtor_if vif;
    chi_link_cfg             cfg;

    function new(string name, fw_component parent, virtual chi_link_xtor_if vif);
        super.new(name, parent, this);
        this.vif = vif;
        cfg = chi_xtor_bridge_util::cfg_of(vif);
        parent.add_runnable(this);
    endfunction

    virtual task rsp(input chi_rsp_flit_t f); vif.send(CHI_CH_RSP, chi_wire::pack_rsp(cfg, f)); endtask
    virtual task dat(input chi_dat_flit_t f); vif.send(CHI_CH_DAT, chi_wire::pack_dat(cfg, f)); endtask

    virtual task run();
        fork
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_REQ, w); t.req(chi_wire::unpack_req(cfg, w)); end
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_DAT, w); t.dat(chi_wire::unpack_dat(cfg, w)); end
        join
    endtask
endclass

// Home-node mirror (SN link) <-> chi_icn_sn_xtor pins. A socket: provides
// chi_sn_rx_if.
class chi_icn_sn_xtor_bridge extends chi_sn_socket_t
        implements chi_sn_rx_if, fw_runnable;
    virtual chi_link_xtor_if vif;
    chi_link_cfg             cfg;

    function new(string name, fw_component parent, virtual chi_link_xtor_if vif);
        super.new(name, parent, this);
        this.vif = vif;
        cfg = chi_xtor_bridge_util::cfg_of(vif);
        parent.add_runnable(this);
    endfunction

    virtual task req(input chi_req_flit_t f); vif.send(CHI_CH_REQ, chi_wire::pack_req(cfg, f)); endtask
    virtual task dat(input chi_dat_flit_t f); vif.send(CHI_CH_DAT, chi_wire::pack_dat(cfg, f)); endtask

    virtual task run();
        fork
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_RSP, w); t.rsp(chi_wire::unpack_rsp(cfg, w)); end
            forever begin chi_wire::wire_t w; vif.recv(CHI_CH_DAT, w); t.dat(chi_wire::unpack_dat(cfg, w)); end
        join
    endtask
endclass

// Link control for one transactor (design §5.4): an export providing
// chi_link_ctrl_if over the wrapper's link state. Bind a component's
// fw_port #(chi_link_ctrl_if) with `fw_root_bind_port.
class chi_link_ctrl_xtor_bridge extends fw_export #(chi_link_ctrl_if)
        implements chi_link_ctrl_if;
    virtual chi_link_xtor_if vif;

    function new(string name, fw_component parent, virtual chi_link_xtor_if vif);
        super.new(name, parent, this);
        this.vif = vif;
    endfunction

    virtual function void set_up(bit up); vif.up_req = up; endfunction
    virtual function logic [3:0] state(); return {vif.tx_link, vif.rx_link}; endfunction
    virtual task wait_run();  while (!vif.link_run())  @(posedge vif.clock); endtask
    virtual task wait_stop(); while (!vif.link_stop()) @(posedge vif.clock); endtask
endclass

// Publishes what a chi_link_mon_xtor saw on the pins (design §5.3): a
// consuming PORT onto chi_mon_if, bound with
//   `fw_root_bind_export(<subscriber export>, <mon>.u_if, chi_link_mon_xtor_bridge)
// Link flits (opcode 0: LCrdReturn) are dropped; everything else becomes one
// chi_msg, stamped with the cycle it was on the pins.
class chi_link_mon_xtor_bridge extends fw_port #(chi_mon_if) implements fw_runnable;
    virtual chi_link_mon_xtor_if vif;
    chi_link_cfg                 cfg;

    function new(string name, fw_component parent, virtual chi_link_mon_xtor_if vif);
        super.new(name, parent);
        this.vif = vif;
        cfg = chi_link_cfg::from_param(vif.p);
        parent.add_runnable(this);
    endfunction

    virtual task run();
        forever begin
            bit              down;
            chi_channel_e    ch;
            chi_wire::wire_t w;
            time             t_obs;
            chi_msg          m;
            vif.pop(down, ch, w, t_obs);
            m = new(vif.link, down ? CHI_DIR_DOWN : CHI_DIR_UP, ch);
            m.t = t_obs;
            case (ch)
                CHI_CH_REQ: begin m.req = chi_wire::unpack_req(cfg, w); if (chi_req_is_lcrd(m.req.opcode)) continue; end
                CHI_CH_RSP: begin m.rsp = chi_wire::unpack_rsp(cfg, w); if (chi_rsp_is_lcrd(m.rsp.opcode)) continue; end
                CHI_CH_SNP: begin m.snp = chi_wire::unpack_snp(cfg, w); if (chi_snp_is_lcrd(m.snp.opcode)) continue; end
                default:    begin m.dat = chi_wire::unpack_dat(cfg, w); if (chi_dat_is_lcrd(m.dat.opcode)) continue; end
            endcase
            t.observe(m);
        end
    endtask
endclass
