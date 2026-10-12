// L3 (design §5.5): fw-hdl's protocol-independent fw_mem_if over a CHI
// requester's chi_xact_if. Each access is one CHI transaction of the
// access's own size, at its natural position in the line:
//   read  -> read_op  (ReadNoSnp by default; ReadOnce for coherent memory)
//   write -> write_op (WriteNoSnpPtl by default; WriteUniquePtl for coherent)
// err = 1 when the transaction completes with DERR or NDERR. An access must
// be naturally aligned and no wider than a line.
class chi_to_mem #(type ADDR = logic [51:0], type DATA = logic [63:0],
                   type STRB = logic [7:0]) extends fw_component;
    `FW_MEM_IMP(ADDR, DATA, STRB, chi_to_mem #(ADDR, DATA, STRB), mem);
    fw_port #(chi_xact_if) xact;

    chi_req_opcode_e read_op  = CHI_REQ_READ_NO_SNP;
    chi_req_opcode_e write_op = CHI_REQ_WRITE_NO_SNP_PTL;
    logic [3:0]      mem_attr = 4'b0000;   // Device=0, Non-cacheable

    localparam int BYTES = $bits(DATA) / 8;

    function new(string name, fw_component parent);
        super.new(name, parent);
    endfunction

    function void build();
        mem  = new(this);
        xact = new("xact", this);
    endfunction

    local function chi_xact_req_t mk(chi_req_opcode_e op, ADDR addr);
        chi_xact_req_t r = chi_xact_req_init();
        r.opcode   = op;
        r.addr     = chi_addr_t'(addr);
        r.size     = chi_size_t'($clog2(BYTES));
        r.mem_attr = mem_attr;
        return r;
    endfunction

    task mem_write(output bit err, input ADDR addr, input DATA data, input STRB strb);
        chi_xact_req_t r = mk(write_op, addr);
        chi_xact_rsp_t s;
        int unsigned   off = int'(addr) & (64 - BYTES);
        for (int i = 0; i < BYTES; i++) begin
            r.data[8*(off + i) +: 8] = data[8*i +: 8];
            r.be[off + i]            = strb[i];
        end
        xact.t.xact(s, r);
        err = (s.resp_err inside {CHI_RESPERR_DERR, CHI_RESPERR_NDERR});
    endtask

    task mem_read(output DATA data, output bit err, input ADDR addr);
        chi_xact_rsp_t s;
        int unsigned   off = int'(addr) & (64 - BYTES);
        xact.t.xact(s, mk(read_op, addr));
        for (int i = 0; i < BYTES; i++) data[8*i +: 8] = s.data[8*(off + i) +: 8];
        err = (s.resp_err inside {CHI_RESPERR_DERR, CHI_RESPERR_NDERR});
    endtask
endclass
