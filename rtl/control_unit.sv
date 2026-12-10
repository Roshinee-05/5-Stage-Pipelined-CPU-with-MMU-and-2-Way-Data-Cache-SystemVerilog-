//=============================================================
// control_unit.sv
// Pure combinational decode: opcode -> ctrl_t bundle.
// Lives in the ID stage.
//=============================================================
module control_unit
    import cpu_pkg::*;
(
    input  opcode_t opcode,
    output ctrl_t   ctrl
);

    always_comb begin
        ctrl = ctrl_bubble();  // safe defaults (all zero / PASS / BR_NONE)

        case (opcode)
            OP_HALT: ctrl.is_halt = 1'b1;

            OP_LOAD: begin
                ctrl.mem_read    = 1'b1;
                ctrl.reg_write_a = 1'b1;
            end

            OP_STORE: begin
                ctrl.mem_write = 1'b1;
                ctrl.reads_a   = 1'b1;   // A is the data being stored
            end

            OP_MOVB: begin
                ctrl.alu_src_imm = 1'b1;
                ctrl.reg_write_b = 1'b1;
            end

            OP_MOVC: begin
                ctrl.alu_src_imm = 1'b1;
                ctrl.reg_write_c = 1'b1;
            end

            OP_ADD:  begin ctrl.alu_op = ALU_ADD; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end
            OP_SUB:  begin ctrl.alu_op = ALU_SUB; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end
            OP_AND:  begin ctrl.alu_op = ALU_AND; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end
            OP_OR:   begin ctrl.alu_op = ALU_OR;  ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end
            OP_XOR:  begin ctrl.alu_op = ALU_XOR; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end
            OP_NOT:  begin ctrl.alu_op = ALU_NOT; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; end
            OP_INC:  begin ctrl.alu_op = ALU_INC; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; end
            OP_DEC:  begin ctrl.alu_op = ALU_DEC; ctrl.reg_write_a = 1'b1; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; end
            OP_CMP:  begin ctrl.alu_op = ALU_CMP; ctrl.write_flags = 1'b1; ctrl.reads_a = 1'b1; ctrl.reads_b = 1'b1; end

            OP_JMP:  begin ctrl.is_branch = 1'b1; ctrl.branch_type = BR_JMP;  end
            OP_JZ:   begin ctrl.is_branch = 1'b1; ctrl.branch_type = BR_JZ;  ctrl.reads_flags = 1'b1; end
            OP_JNZ:  begin ctrl.is_branch = 1'b1; ctrl.branch_type = BR_JNZ; ctrl.reads_flags = 1'b1; end
            OP_CALL: begin ctrl.is_branch = 1'b1; ctrl.branch_type = BR_CALL; end
            OP_RET:  begin ctrl.is_branch = 1'b1; ctrl.branch_type = BR_RET;  end

            OP_PUSH: begin ctrl.is_push = 1'b1; ctrl.reads_a = 1'b1; end
            OP_POP:  begin ctrl.is_pop = 1'b1; ctrl.reg_write_a = 1'b1; end

            OP_TLBWR: begin ctrl.is_tlbwr = 1'b1; ctrl.reads_b = 1'b1; end

            default: ; // OP_NOP / illegal -> bubble defaults already set
        endcase
    end

endmodule : control_unit
