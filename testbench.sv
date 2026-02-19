class transaction;
    rand bit op;//to randomize the operation if op=1 write else read
    bit wr, rd, full, empty;
    
    bit [7:0] data_in, data_out;
    
    constraint oper_ctrl
    {
        op dist {1 :/ 50, 0 :/ 50}; //To make  write and read 50% each
    }
endclass

//Generator class

class generator;
    transaction tr;
    mailbox #(transaction) gen2drv;
    
    int count = 0; //counts the no stmuli generated
    int i = 0;
    
    event next; //Event to signal when to send transaction
    event done; //Event to signal the completion of requested no of transactions
    
    function new(mailbox #(transaction) gen2drv);
        this.gen2drv = gen2drv;
        tr = new();
    endfunction
    
    task run(); //Class random and generates random read and write
        repeat(count)
        begin
            assert(tr.randomize())
            else $error("Randomization failed");
            
            i++;// just increases the count of iteration
            
            gen2drv.put(tr);
            
            $display("[GEN] : operator : %0b, iteration=%0b", tr.op, i);
            
            @(next);//waits until next transaction occurs
            
        end
        
        -> done;//Triggers done after generating all stmilus of requested count
        
    endtask
        
endclass

//Driver class

class driver;
    virtual fifo_if vif;
    mailbox #(transaction) gen2drv;
    
    transaction tr;
    
    function new(mailbox #(transaction) gen2drv);
        this.gen2drv = gen2drv;
    endfunction
    
    task reset();
        vif.rst <= 1'b1;
        vif.rd <= 1'b0;
        vif.wr <= 1'b0;
        vif.data_in <= 1'b0;
        
        repeat(5) @(posedge vif.clk); // wait for 5 clk and make rst to 0 again
        vif.rst <= 1'b0;
        $display("[DRV] reset completed");
    endtask
    
    task write(); //task to write data inoto fifo
        @(posedge vif.clk);
        vif.rst <= 1'b0;
        vif.rd <= 1'b0;
        vif.wr <= 1'b1;
        vif.data_in <= $urandom_range(1, 10);//generates random data between 1 and 10
        @(posedge vif.clk);
        vif.wr <= 1'b0;
        $display("[DRV] : Data written data = %0d", vif.data_in);
        @(posedge vif.clk);// wait for one more clock before finish
    endtask
    
    task read();
        @(posedge vif.clk);
        vif.rst <= 0;
        vif.wr <= 0;
        vif.rd <= 1;
        @(posedge vif.clk);
        vif.rd <= 0;
        
        $display("[DRV] read");
        @(posedge vif.clk);
    endtask
    
    task run();
        forever 
        begin
            gen2drv.get(tr);
            if(tr.op == 1'b1)
                write();
            else
                read();
        end
        
    endtask
    
    
endclass

//Monitor

class monitor;
    virtual fifo_if vif;
    transaction tr;
    mailbox #(transaction) mon2scb;
    
    function new(mailbox #(transaction) mon2scb);
        this.mon2scb = mon2scb;
    
    endfunction
    
    task run();
        tr = new();
        
        forever 
        begin
            repeat(2) @(posedge vif.clk);
            tr.wr = vif.wr;
            tr.rd = vif.rd;
            tr.data_in = vif.data_in;
            tr.full = vif.full;
            tr.empty = vif.empty;
            @(posedge vif.clk);
            tr.data_out = vif.data_out;
            
            mon2scb.put(tr);
            $display("[MON] : Wr:%0b, rd:%0b, din:%0d, dout:%0d, full=%0b, empty=%0b", tr.wr, tr.rd, tr.data_in, tr.data_out, tr.full, tr.empty);
            
        end
        
    endtask
    
endclass

//Score board class

class scoreboard;
    mailbox #(transaction) mon2scb;
    transaction tr;
    
    event next;
    
    bit [7:0] din[$]; //quque to make golden logic
    bit [7:0] temp; //temp data storage
    
    int err = 0; //Error count
    
    function new(mailbox #(transaction) mon2scb);
        this.mon2scb = mon2scb;
    endfunction
    
    task run();
        forever
        begin
            mon2scb.get(tr);
            
              $display("[SCO] : Wr:%0d rd:%0d din:%0d dout:%0d full:%0d empty:%0d", tr.wr, tr.rd, tr.data_in, tr.data_out, tr.full, tr.empty);
              
              if(tr.wr && !(tr.full)) //golden logic using queue
              begin
                din.push_front(tr.data_in);
                $display("[SCO] : DATA STORED IN QUEUE :%0d", tr.data_in);
              end
              
              if(tr.rd && !(tr.empty))
              begin
                  temp = din.pop_back();
              end
              
              if(temp == tr.data_out)
                $display("Matched");
              else
              begin
                $error("Error Data Mismatched");
                err++;
              end
                
                -> next;
              
        end
        
    
    endtask
    
endclass

//Envirnoment

class envirnoment;
    generator gen;
    driver drv;
    monitor mon;
    scoreboard scb;
    
    mailbox #(transaction) gen2drv;
    mailbox #(transaction) mon2scb;
    
    event nextgs;
    
    virtual fifo_if vif;
    
    function new(virtual fifo_if vif);
       
        gen2drv = new();
        mon2scb = new();
        
        gen = new(gen2drv);
        drv = new(gen2drv);
        
        mon = new(mon2scb);
        scb = new(mon2scb);
        
        this.vif = vif;
        drv.vif = this.vif;
        mon.vif = this.vif;
        scb.next = nextgs;
        gen.next = nextgs;
        
    endfunction
    
    task pre_test();
        drv.reset();
    endtask
    
    task test();
        fork
            gen.run();
            drv.run();
            mon.run();
            scb.run();
            
        join_any
    endtask
    
    task post_test();
        wait(gen.done.triggered);
        $display();
        $display("Error count = ", scb.err);
        $display();
        
        $finish();
        
        
    endtask
    
    task run();
        pre_test();
        test();
        post_test();
    endtask
    
endclass

//Top module

module tb;
    fifo_if vif();
    
    fifo dut(
     vif.clk, vif.rst, vif.wr, vif.rd,
     vif.data_in,
     vif.full, vif.empty,
     vif.data_out
    );
    
    initial
        vif.clk = 0;
     
    always #10 vif.clk = ~vif.clk;
    
    envirnoment env;
    
    initial
    begin
        env = new(vif);
        env.gen.count = 10;
        env.run();
    end
    
endmodule






