require "./spec_helper"

private def print_table(*args : String) : String
  input, feed = IO.pipe
  result, output = IO.pipe
  feed << "name,qty\napple,3\npear,10\n"
  feed.close
  Conchula.with_context(Conchula::Context.new(input, output, STDERR, {"TERM" => "dumb", "NO_COLOR" => "1"})) do
    Conchula.main(["table", "--print", *args])
  end
  output.close
  result.gets_to_end
end

describe "conchula table --print" do
  it "draws only the lines between cells with --border inner" do
    print_table("--border", "inner").should eq(<<-TABLE)
     name  │ qty 
    ───────┼─────
     apple │ 3   
     pear  │ 10  

    TABLE
  end

  it "frames the table with the other borders" do
    print_table("--border", "normal").lines.first.should eq("┌───────┬─────┐")
  end
end
