require "./spec_helper"

private alias Edit = Conchula::Commands::Edit
private alias TUI = Conchula::TUI

# Returns an editor of the file at *path*, started as the program would.
private def start(path : String, **options) : Edit::Model
  model = Edit::Model.new(path, **options)
  model.init
  Drive.resize(model, 100, 12)
  model
end

# Yields the path of a file holding *text*, and an editor of it.
private def editing(text : String = "one\ntwo\n", **options, & : String, Edit::Model ->)
  path = File.tempname("edit", ".txt")
  File.write(path, text)
  model = start(path, **options)
  begin
    yield path, model
  ensure
    File.delete?(path)
  end
end

# Changes the file at *path* as another program would.
private def change_on_disk(path : String, text : String) : Nil
  File.write(path, text)
  File.touch(path, Time.utc + 1.minute)
end

private def footer(model : Edit::Model) : String
  Drive.lines(model).last
end

describe Conchula::Commands::Edit do
  describe "saving" do
    it "writes the file and stays open" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        Drive.press(model, "ctrl+s").should be_nil
        File.read(path).should eq("two\n")
        model.editor.modified?.should be_false
      end
    end

    it "saves while inserting" do
      editing do |path, model|
        Drive.press(model, "i", "a", "ctrl+s")
        File.read(path).should eq("aone\ntwo\n")
        model.editor.inserting?.should be_true
      end
    end

    it "creates a missing file on the first save only" do
      path = File.tempname("edit", ".txt")
      begin
        model = start(path)
        Drive.press(model, "i", "h", "i")
        File.exists?(path).should be_false
        Drive.press(model, "ctrl+s")
        File.read(path).should eq("hi\n")
      ensure
        File.delete?(path)
      end
    end

    it "shows why saving failed and keeps the text" do
      path = File.join(File.tempname("edit", ""), "missing", "file.txt")
      model = start(path)
      Drive.press(model, "i", "h", "i")
      Drive.press(model, "ctrl+s").should be_nil
      footer(model).should start_with("unable to save file.txt: ")
      model.editor.modified?.should be_true
      Drive.press(model, "esc")
      footer(model).should_not contain("unable to save")
    end
  end

  describe "quitting" do
    it "quits at once without changes" do
      editing do |_, model|
        Drive.press(model, "ctrl+q").should eq(TUI::QUIT)
        model.view.should eq("")
      end
    end

    it "aborts at once without changes" do
      editing { |_, model| Drive.press(model, "ctrl+c").should eq(TUI::INTERRUPT) }
    end

    it "asks before losing changes" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        Drive.press(model, "ctrl+q").should be_nil
        footer(model).should contain("Save changes to #{File.basename(path)}?")
      end
    end

    it "saves and quits" do
      editing do |path, model|
        Drive.press(model, "x", "d", "ctrl+q", "s").should eq(TUI::QUIT)
        File.read(path).should eq("two\n")
      end
    end

    it "discards and quits" do
      editing do |path, model|
        Drive.press(model, "x", "d", "ctrl+q", "d").should eq(TUI::QUIT)
        File.read(path).should eq("one\ntwo\n")
      end
    end

    it "goes back to editing" do
      editing do |path, model|
        Drive.press(model, "x", "d", "ctrl+q", "esc").should be_nil
        footer(model).should contain("ctrl+q quit")
        Drive.press(model, "ctrl+s").should be_nil
        File.read(path).should eq("two\n")
      end
    end

    it "ignores other keys and pastes while asking" do
      editing do |_, model|
        Drive.press(model, "x", "d", "ctrl+q", "x").should be_nil
        Drive.paste(model, "pasted")
        model.editor.value.should eq("two\n")
        footer(model).should contain("Save changes")
      end
    end

    it "aborts from the question without saving" do
      editing do |path, model|
        Drive.press(model, "x", "d", "ctrl+c").should be_nil
        Drive.press(model, "ctrl+c").should eq(TUI::INTERRUPT)
        File.read(path).should eq("one\ntwo\n")
      end
    end

    it "stays open when saving on the way out fails" do
      model = start(File.join(File.tempname("edit", ""), "missing", "file.txt"))
      Drive.press(model, "i", "h", "i", "ctrl+q", "s").should be_nil
      footer(model).should start_with("unable to save file.txt: ")
    end
  end

  describe "a file changed on disk" do
    it "asks before overwriting it" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        change_on_disk(path, "theirs\n")
        Drive.press(model, "ctrl+s").should be_nil
        footer(model).should contain("changed on disk.")
        File.read(path).should eq("theirs\n")
        Drive.press(model, "o").should be_nil
        File.read(path).should eq("two\n")
        model.editor.modified?.should be_false
      end
    end

    it "quits after overwriting on the way out" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        change_on_disk(path, "theirs\n")
        Drive.press(model, "ctrl+q", "s").should be_nil
        Drive.press(model, "o").should eq(TUI::QUIT)
        File.read(path).should eq("two\n")
      end
    end

    it "reloads it, and undo brings the edited text back" do
      editing do |path, model|
        Drive.press(model, "i", "a")
        change_on_disk(path, "theirs\n")
        Drive.press(model, "ctrl+s", "r").should be_nil
        model.editor.value.should eq("theirs\n")
        model.editor.inserting?.should be_false
        model.editor.modified?.should be_false
        Drive.press(model, "u")
        model.editor.value.should eq("aone\ntwo\n")
      end
    end

    it "keeps both when cancelled" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        change_on_disk(path, "theirs\n")
        Drive.press(model, "ctrl+s", "esc").should be_nil
        File.read(path).should eq("theirs\n")
        model.editor.value.should eq("two\n")
      end
    end

    it "says so when reloading fails" do
      editing do |path, model|
        Drive.press(model, "x", "d")
        change_on_disk(path, "theirs\n")
        Drive.press(model, "ctrl+s")
        File.delete(path)
        Drive.press(model, "r").should be_nil
        footer(model).should start_with("unable to reload #{File.basename(path)}: ")
        model.editor.value.should eq("two\n")
      end
    end
  end

  describe "the screen" do
    it "lists the keys on f1 and closes the list again" do
      editing do |_, model|
        Drive.resize(model, 160, 60)
        Drive.press(model, "f1")
        screen = Drive.lines(model).join('\n')
        screen.should contain("File")
        screen.should contain("ctrl+s")
        Drive.press(model, "x", "d", "esc")
        model.editor.value.should eq("one\ntwo\n")
        Drive.lines(model).join('\n').should_not contain("abort")
      end
    end

    it "fits any size" do
      editing("a long line that has to wrap somewhere\n" * 20) do |_, model|
        {1, 2, 5, 20, 80}.each do |width|
          {1, 2, 5, 24}.each do |height|
            Drive.resize(model, width, height)
            Drive.widest(model).should be <= width
            model.view.split('\n').size.should be <= height
          end
        end
      end
    end

    it "fits a question on any size" do
      editing do |_, model|
        Drive.press(model, "x", "d", "ctrl+q")
        {1, 5, 20, 80}.each do |width|
          {1, 2, 3, 24}.each do |height|
            Drive.resize(model, width, height)
            Drive.widest(model).should be <= width
            model.view.split('\n').size.should be <= height
          end
        end
        Drive.resize(model, 80, 1)
        footer(model).should contain("Save changes")
      end
    end

    it "gives the footer's row to the text without help" do
      editing(show_help: false) do |_, model|
        model.editor.height.should eq(12)
        Drive.press(model, "x", "d", "ctrl+q")
        model.editor.height.should eq(11)
        footer(model).should contain("Save changes")
        Drive.press(model, "esc")
        model.editor.height.should eq(12)
      end
    end
  end

  it "reports a path it cannot read" do
    expect_raises(Conchula::Error, "unable to read #{Dir.tempdir}: ") { Edit::Model.new(Dir.tempdir) }
  end
end
