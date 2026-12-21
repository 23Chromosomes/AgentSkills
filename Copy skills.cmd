@echo off
rem Copy skills: double-click this file. A window opens with tick boxes.
rem Copies the skills from the "skills" folder next to this file to Claude, Codex and Antigravity.
set "SKILLCOPY_SELF=%~f0"
rem One block, so cmd has read all of it before the window opens: the file may change meanwhile.
(
powershell -NoProfile -ExecutionPolicy Bypass -STA -Command "try { $s=[IO.File]::ReadAllText($env:SKILLCOPY_SELF); iex $s.Substring($s.LastIndexOf('#:PS-BEGIN')) } catch { Write-Host ('Copy skills had to stop: ' + $_.Exception.Message); exit 1 }"
if errorlevel 1 pause
exit /b
)
#:PS-BEGIN
# ---------------------------------------------------------------------------------------------
# Every folder with a SKILL.md inside "skills" is one row. Only ticked skills are copied, and only
# to ticked tools. An older copy of the same skill goes to the Recycle Bin first. Other skills in
# the tools' folders are never touched.
#
# Test settings (set before starting):
#   SKILLCOPY_MODE=list      prints the status of every skill, opens no window, copies nothing
#   SKILLCOPY_MODE=selftest  builds the window without showing it, then copies everything
#   SKILLCOPY_HOME=<folder>  used instead of your user folder (selftest requires it)
# ---------------------------------------------------------------------------------------------
$ErrorActionPreference = 'Stop'
$Mode = "$env:SKILLCOPY_MODE"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# SkillTip: the box with the full text while you point at a cell. It is a small window of its own, so the
# lists under it never have to be redrawn. The mouse goes straight through it and it never takes the focus.
# SkillHeader: gives only the column headings of a list another font.
# SkillBin: moves a folder to the Recycle Bin. Windows asks first when it would have to delete it for good.
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;
public class SkillTip : Form {
    public SkillTip() {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        BackColor = SystemColors.Info;
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams {
        get { CreateParams c = base.CreateParams; c.ExStyle |= 0x08000080; return c; }   // no focus, not in Alt+Tab
    }
    protected override void WndProc(ref Message m) {
        if (m.Msg == 0x84) { m.Result = (System.IntPtr)(-1); return; }                   // mouse goes through
        base.WndProc(ref m);
    }
    const TextFormatFlags Flags = TextFormatFlags.NoPrefix;
    public Size SizeFor(string text) {
        Size s = TextRenderer.MeasureText(text, Font, Size.Empty, Flags);
        return new Size(s.Width + 10, s.Height + 10);
    }
    protected override void OnPaint(PaintEventArgs e) {
        e.Graphics.Clear(BackColor);
        e.Graphics.DrawRectangle(SystemPens.ControlDarkDark, 0, 0, Width - 1, Height - 1);
        TextRenderer.DrawText(e.Graphics, Text, Font, new Point(5, 5), SystemColors.InfoText, Flags);
    }
}
public static class SkillHeader {
    [DllImport("user32.dll")]
    static extern IntPtr SendMessage(IntPtr window, int message, IntPtr w, IntPtr l);
    public static void SetFont(ListView list, Font font) {
        IntPtr header = SendMessage(list.Handle, 0x101F, IntPtr.Zero, IntPtr.Zero);
        if (header != IntPtr.Zero) { SendMessage(header, 0x30, font.ToHfont(), (IntPtr)1); }
    }
}
public static class SkillBin {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEOPSTRUCT {
        public IntPtr hwnd;
        public uint wFunc;
        [MarshalAs(UnmanagedType.LPWStr)] public string pFrom;
        [MarshalAs(UnmanagedType.LPWStr)] public string pTo;
        public ushort fFlags;
        [MarshalAs(UnmanagedType.Bool)] public bool fAnyOperationsAborted;
        public IntPtr hNameMappings;
        [MarshalAs(UnmanagedType.LPWStr)] public string lpszProgressTitle;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    static extern int SHFileOperation(ref SHFILEOPSTRUCT op);
    public static void Recycle(string path) {
        if (IntPtr.Size != 8) { throw new Exception("this needs 64-bit Windows PowerShell"); }
        SHFILEOPSTRUCT op = new SHFILEOPSTRUCT();
        op.wFunc = 3;
        op.pFrom = path + '\0' + '\0';
        op.fFlags = 0x0040 | 0x0010 | 0x0004 | 0x0400 | 0x4000;   // undo, no questions, silent, no error windows, warn before a real delete
        SHFileOperation(ref op);
    }
}
"@

$UserHome = [Environment]::GetFolderPath('UserProfile')
if ($env:SKILLCOPY_HOME) { $UserHome = $env:SKILLCOPY_HOME }
elseif ($Mode -eq 'selftest') { 'selftest needs SKILLCOPY_HOME'; exit 1 }

$Source = Join-Path (Split-Path -Parent $env:SKILLCOPY_SELF) 'skills'
# Claude Code and Codex can be told to use another folder; the normal one is used when that folder isn't there.
function Get-ToolRoot([string]$Default, [string]$Custom) {
    if ($Custom -and -not $env:SKILLCOPY_HOME -and (Test-Path -LiteralPath $Custom -PathType Container)) { return (Get-Item -LiteralPath $Custom -Force).FullName.TrimEnd('\') }
    return Join-Path $UserHome $Default
}
$Tools = @(
    [pscustomobject]@{ Name = 'Claude';      Root = (Get-ToolRoot '.claude' $env:CLAUDE_CONFIG_DIR); Box = $null }
    [pscustomobject]@{ Name = 'Codex';       Root = (Get-ToolRoot '.codex' $env:CODEX_HOME);         Box = $null }
    [pscustomobject]@{ Name = 'Antigravity'; Root = (Join-Path $UserHome '.gemini\config');          Box = $null }
)
$NoAccess = @{}   # folders that exist but can't be read

# The folders in a folder. One that isn't there is simply empty; one that can't be read is remembered.
function Get-SubFolders([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Container -ErrorAction SilentlyContinue)) { return }
    try { Get-ChildItem -LiteralPath $Path -Directory -Force -ErrorAction Stop } catch { $NoAccess[$Path] = $true }
}

# What the script could not find, in plain words. Empty when everything is there.
function Get-Notices {
    if (-not (Test-Path -LiteralPath $Source -PathType Container)) {
        "Can't find the skills folder: $Source. Put this script next to a folder named 'skills'."
    } else {
        if (@(Get-Skills).Count -eq 0) { "Can't find any skills in $Source. Every skill needs its own folder with a SKILL.md in it." }
        $no = @(Get-SubFolders $Source | Where-Object { -not (Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf) } | ForEach-Object { $_.Name })
        if ($no.Count -gt 0) { "Left out, can't find a SKILL.md in: " + ($no -join ', ') }
    }
    foreach ($t in $Tools) {
        if (-not (Test-Path -LiteralPath $t.Root -PathType Container)) { "Can't find $($t.Name) on this PC (no folder $($t.Root)). Tick it only if you want that folder to be made." }
    }
    foreach ($k in @($NoAccess.Keys | Sort-Object)) { "Can't read this folder: $k" }
}

function Get-Skills {
    Get-SubFolders $Source |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') -PathType Leaf } | Sort-Object Name
}

function Test-Link([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    return [bool]((Get-Item -LiteralPath $Path -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)
}

# Relative path -> content. Line endings are ignored, because Git changes them on Windows.
function Get-Contents([string]$Folder) {
    $map = @{}
    $latin = [Text.Encoding]::GetEncoding(28591)   # keeps every byte as it is
    $base = (Get-Item -LiteralPath $Folder -Force).FullName.TrimEnd('\')
    foreach ($f in @(Get-ChildItem -LiteralPath $base -Recurse -Force -File)) {
        $map[$f.FullName.Substring($base.Length + 1)] = $latin.GetString([IO.File]::ReadAllBytes($f.FullName)).Replace("`r`n", "`n")
    }
    return $map
}

function Get-Status($Skill, $Tool) {
    $target = Join-Path $Tool.Root ('skills\' + $Skill.Name)
    if (-not (Test-Path -LiteralPath $target)) { return 'Not installed' }
    try {
        if (Test-Link $target) { return 'Link (skipped)' }
        $a = Get-Contents $Skill.FullName
        $b = Get-Contents $target
        if ($a.Count -ne $b.Count) { return 'Different' }
        foreach ($k in $a.Keys) { if (-not $b.ContainsKey($k) -or $a[$k] -cne $b[$k]) { return 'Different' } }
        return 'Up to date'
    } catch { return 'Cannot read' }
}

# Returns '' when copied, else a short reason. The new copy is complete before the old one is moved away.
function Copy-Skill($Skill, $Tool) {
    $root   = Join-Path $Tool.Root 'skills'
    $target = Join-Path $root $Skill.Name
    $stage  = Join-Path $Tool.Root ('.skillcopy-' + [guid]::NewGuid().ToString('N'))
    $binned = $false
    try {
        if (-not (Test-Path -LiteralPath (Join-Path $Skill.FullName 'SKILL.md') -PathType Leaf)) { return "can't find it in the skills folder any more" }
        if ((Test-Link $root) -or (Test-Link $target)) { return 'is a link to another place, skipped' }
        [void](New-Item -ItemType Directory -Path $root -Force)
        Copy-Item -LiteralPath $Skill.FullName -Destination $stage -Recurse -Force
        if (Test-Path -LiteralPath $target) {
            [SkillBin]::Recycle($target)
            if (Test-Path -LiteralPath $target) { return 'the old copy could not be moved to the Recycle Bin (is it in use?)' }
            $binned = $true
        }
        try { [IO.Directory]::Move($stage, $target) } catch { Copy-Item -LiteralPath $stage -Destination $target -Recurse -Force }
        return ''
    } catch {
        $why = $_.Exception.Message
        if ($binned) { $why += ' The old copy is in the Recycle Bin.' }
        return $why
    } finally {
        if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

function Get-Folders([string]$Base, [string]$Pattern) {
    return @(Get-Item -Path ([WildcardPattern]::Escape($Base) + '\' + $Pattern) -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.PSIsContainer -and $_.Name -notlike '.*' })
}

function New-Place([string]$Path, [string]$From) { [pscustomobject]@{ Path = $Path; From = $From } }

# All folders, besides its own skills folder, where a tool finds skills.
function Get-OtherPlaces($Tool) {
    if ($Tool.Name -eq 'Claude') {
        # Synced from your claude.ai account: one subfolder per account.
        foreach ($d in (Get-Folders $Tool.Root 'skills\synced\*')) { New-Place $d.FullName 'claude.ai account' }
        foreach ($d in (Get-Folders $Tool.Root 'plugins\synced\*\*')) {
            $name = $d.Name
            try { $name = ([IO.File]::ReadAllText((Join-Path $d.FullName '.claude-plugin\plugin.json')) | ConvertFrom-Json).name } catch { }
            New-Place (Join-Path $d.FullName 'skills') "$name plugin"
        }
        # Claude Desktop (chat and Cowork) keeps its own set.
        foreach ($base in 'AppData\Local\Claude-Data\*', 'AppData\Roaming\Claude') {
            foreach ($d in (Get-Folders $UserHome ($base + '\local-agent-mode-sessions\skills-plugin\*\*'))) {
                New-Place (Join-Path $d.FullName 'skills') 'Claude Desktop'
            }
        }
    }
    if ($Tool.Name -eq 'Codex') {
        New-Place (Join-Path $Tool.Root 'skills\.system') 'Built in'
        New-Place (Join-Path $UserHome '.agents\skills') '.agents folder'
        $config = ''
        try { $config = [IO.File]::ReadAllText((Join-Path $Tool.Root 'config.toml')) } catch { }
        foreach ($d in (Get-Folders $Tool.Root 'plugins\cache\*\*')) {
            $id = [regex]::Escape($d.Name + '@' + $d.Parent.Name)
            if ($config -match ('(?m)^\[plugins\."' + $id + '"\][^\[]*?^enabled\s*=\s*false')) { continue }   # turned off
            $version = Get-Folders $d.FullName '*' | Sort-Object LastWriteTime | Select-Object -Last 1
            if ($version) { New-Place (Join-Path $version.FullName 'skills') ($d.Name + ' plugin') }
        }
    }
    if ($Tool.Name -eq 'Antigravity') {
        $gemini = Split-Path -Parent $Tool.Root
        # The app and the command line each keep their own copy; a skill in both is shown once.
        New-Place (Join-Path $gemini 'antigravity\builtin\skills') 'Built in'
        New-Place (Join-Path $gemini 'antigravity-cli\builtin\skills') 'Built in'
        New-Place (Join-Path $UserHome '.agents\skills') '.agents folder'
        New-Place (Join-Path $gemini 'skills') 'agy skills folder'
        New-Place (Join-Path $gemini 'antigravity-cli\skills') 'agy skills folder'
        foreach ($d in (Get-Folders $Tool.Root 'plugins\*')) { New-Place (Join-Path $d.FullName 'skills') ($d.Name + ' plugin') }
    }
}

# Shown with 'Show built-in skills': they come with the tool.
$BuiltInSources = @('Built in', 'Claude Desktop')

# Skills the tools have that are not in the source folder, one object per tool, skill and source.
function Get-OtherSkills {
    $own = @(Get-Skills | ForEach-Object { $_.Name })
    foreach ($t in $Tools) {
        $seen = @{}    # skill name -> the sources it was found in
        $places = @(New-Place (Join-Path $t.Root 'skills') 'Installed by you') + @(Get-OtherPlaces $t)
        foreach ($p in $places) {
            foreach ($d in @(Get-SubFolders $p.Path)) {
                if (-not (Test-Path -LiteralPath (Join-Path $d.FullName 'SKILL.md') -PathType Leaf)) { continue }
                if ($p.From -eq 'Installed by you' -and $own -contains $d.Name) { continue }   # already in the upper list
                if ($seen[$d.Name] -contains $p.From) { continue }
                if ($p.From -eq 'Claude Desktop' -and $seen[$d.Name]) { continue }   # mostly the same skills as from claude.ai
                $seen[$d.Name] = @($seen[$d.Name]) + $p.From
                [pscustomobject]@{ Tool = $t.Name; Name = $d.Name; From = $p.From; Path = $d.FullName }
            }
        }
    }
}

# The rows of one tool: skills you can act on first, every plugin as one row, built-in skills last.
function Get-OtherRows($Skills) {
    $order = @('Installed by you', '.agents folder', 'agy skills folder', 'claude.ai account', 'Plugin') + $BuiltInSources
    $rows = @($Skills | Where-Object { $_.From -notlike '* plugin' } | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; From = $_.From; Folder = (Split-Path -Parent $_.Path); Tip = $_.Path }
    })
    foreach ($g in @($Skills | Where-Object { $_.From -like '* plugin' } | Group-Object From)) {
        $word = 'skills'
        if ($g.Count -eq 1) { $word = 'skill' }
        $rows += [pscustomobject]@{
            Name = "$($g.Name) ($($g.Count) $word)"; From = 'Plugin'; Folder = (Split-Path -Parent $g.Group[0].Path)
            Tip = ((@($g.Group | ForEach-Object { $_.Name } | Sort-Object) + '' + (Split-Path -Parent $g.Group[0].Path)) -join "`r`n")
        }
    }
    return @($rows | Sort-Object { [array]::IndexOf($order, $_.From) }, Name)
}

if ($Mode -eq 'list') {
    foreach ($s in @(Get-Skills)) {
        '{0,-24} {1}' -f $s.Name, (($Tools | ForEach-Object { $_.Name + ': ' + (Get-Status $s $_) }) -join '   ')
    }
    'Other:'
    $lines = @(Get-OtherSkills)
    $lines | ForEach-Object { '{0,-12} {1,-45} {2}' -f $_.Tool, $_.Name, $_.From }
    Get-Notices
    exit 0
}

# ---- The window -----------------------------------------------------------------------------------
[System.Windows.Forms.Application]::EnableVisualStyles()

# Anything unexpected in the window: a plain message, and the window stays open.
[System.Windows.Forms.Application]::add_ThreadException({
    param($sender, $e)
    if ($Mode) { [Console]::WriteLine('ERROR in the window: ' + $e.Exception.Message); return }
    [void][System.Windows.Forms.MessageBox]::Show("Something went wrong:`r`n$($e.Exception.Message)", 'Copy skills', 'OK', 'Warning')
})

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Copy skills (Claude, Codex, Antigravity)'
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.Size = New-Object System.Drawing.Size([Math]::Min(1640, $screen.Width - 40), [Math]::Min(760, $screen.Height - 40))
$form.MinimumSize = New-Object System.Drawing.Size(900, 480)
$form.StartPosition = 'CenterScreen'

$info = New-Object System.Windows.Forms.Label
$info.Dock = 'Top'
$info.Height = 46
$info.Padding = New-Object System.Windows.Forms.Padding(10, 8, 10, 4)
$info.Text = "Tick the skills and the tools. Older copies of ticked skills go to the Recycle Bin.`r`n" +
             "Other skills you installed are not touched."

# Only there when something can't be found.
$notice = New-Object System.Windows.Forms.Label
$notice.Dock = 'Top'
$notice.UseMnemonic = $false
$notice.Visible = $false
$notice.ForeColor = [System.Drawing.Color]::Firebrick
$notice.Padding = New-Object System.Windows.Forms.Padding(10, 2, 10, 4)

$toolBar = New-Object System.Windows.Forms.FlowLayoutPanel
$toolBar.Dock = 'Top'
$toolBar.Height = 40
$toolBar.Padding = New-Object System.Windows.Forms.Padding(8, 4, 8, 4)
$lbl = New-Object System.Windows.Forms.Label
$lbl.Text = 'Copy to:'
$lbl.AutoSize = $true
$lbl.Padding = New-Object System.Windows.Forms.Padding(0, 8, 4, 0)
$toolBar.Controls.Add($lbl)

$list = New-Object System.Windows.Forms.ListView
$list.Dock = 'Fill'
$list.View = 'Details'
$list.CheckBoxes = $true
$list.FullRowSelect = $true
[void]$list.Columns.Add('Skill', 235)
foreach ($t in $Tools) { [void]$list.Columns.Add($t.Name, 315) }

# Lower list: only shows what else is installed, so it has no tick boxes.
$other = New-Object System.Windows.Forms.ListView
$other.Dock = 'Fill'
$other.View = 'Details'
$other.FullRowSelect = $false
foreach ($t in $Tools) {
    [void]$other.Columns.Add($t.Name, 205)
    [void]$other.Columns.Add('Source', 155)
}
$tip = New-Object SkillTip
$tipTimer = New-Object System.Windows.Forms.Timer
$tipTimer.Interval = 150
$Hover = @{ Key = ''; Text = ''; Cell = [System.Drawing.Rectangle]::Empty }


$otherTitle = New-Object System.Windows.Forms.Label
$otherTitle.Dock = 'Top'
$otherTitle.Height = 26
$otherTitle.Padding = New-Object System.Windows.Forms.Padding(8, 6, 0, 0)

$showAccount = New-Object System.Windows.Forms.CheckBox
$showAccount.Dock = 'Right'
$showAccount.Width = 190
$showAccount.Checked = $true
$otherTitle.Controls.Add($showAccount)
$showPlugins = New-Object System.Windows.Forms.CheckBox
$showPlugins.Dock = 'Right'
$showPlugins.Width = 150
$showPlugins.Checked = $true
$otherTitle.Controls.Add($showPlugins)
$showBuiltIn = New-Object System.Windows.Forms.CheckBox
$showBuiltIn.Dock = 'Right'
$showBuiltIn.Width = 180
$showBuiltIn.Checked = $true
$otherTitle.Controls.Add($showBuiltIn)

$split = New-Object System.Windows.Forms.SplitContainer
$split.Orientation = 'Horizontal'
$split.Size = New-Object System.Drawing.Size(800, 530)
$split.Panel1MinSize = 80
$split.Panel2MinSize = 80
$split.SplitterDistance = 250
$split.Dock = 'Fill'
$split.Panel1.Controls.Add($list)
$split.Panel2.Controls.Add($other)
$split.Panel2.Controls.Add($otherTitle)

$panel = New-Object System.Windows.Forms.FlowLayoutPanel
$panel.Dock = 'Bottom'
$panel.Height = 48
$panel.Padding = New-Object System.Windows.Forms.Padding(8, 8, 8, 4)

function New-Button([string]$Text, [int]$Width) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Width = $Width
    $b.Height = 30
    return $b
}
$btnAll     = New-Button 'Tick all' 80
$btnNone    = New-Button 'Untick all' 80
$btnRefresh = New-Button 'Refresh' 80
$btnCopy    = New-Button 'Copy ticked skills' 150
$btnClose   = New-Button 'Close' 80
$status = New-Object System.Windows.Forms.Label
$status.AutoSize = $true
$status.Padding = New-Object System.Windows.Forms.Padding(12, 8, 0, 0)
$panel.Controls.AddRange(@($btnAll, $btnNone, $btnRefresh, $btnCopy, $btnClose, $status))

$form.Controls.Add($split)
$form.Controls.Add($toolBar)
$form.Controls.Add($notice)
$form.Controls.Add($info)
$form.Controls.Add($panel)
$split.BringToFront()
$tip.Owner = $form

function Update-Status {
    $s = @($list.Items | Where-Object { $_.Checked }).Count
    $t = @($Tools | Where-Object { $_.Box.Checked }).Count
    $status.Text = "$s skills, $t tools ticked."
    $btnCopy.Enabled = ($s -gt 0 -and $t -gt 0)
}

foreach ($t in $Tools) {
    $box = New-Object System.Windows.Forms.CheckBox
    $box.Text = $t.Name
    $box.AutoSize = $true
    $box.Padding = New-Object System.Windows.Forms.Padding(4, 4, 0, 0)
    $box.Checked = Test-Path -LiteralPath $t.Root -PathType Container   # only tools you have
    $box.Add_CheckedChanged({ Update-Status })
    $t.Box = $box
    $toolBar.Controls.Add($box)
    $open = New-Button 'Open folder' 85
    $open.Height = 26
    $open.Margin = New-Object System.Windows.Forms.Padding(3, 2, 20, 0)
    $open.Tag = Join-Path $t.Root 'skills'
    $open.Add_Click({
        $folder = $this.Tag
        if (Test-Path -LiteralPath $folder -PathType Container) { Invoke-Safe { Invoke-Item -LiteralPath $folder } }
        else { [void][System.Windows.Forms.MessageBox]::Show("Can't find this folder. It is made when you copy a skill to it.`r`n`r`n$folder", 'Copy skills', 'OK', 'Information') }
    })
    $toolBar.Controls.Add($open)
}

# What each list is sorted on. Click a heading to sort on it, click it again to turn the order around.
$Sort = @{ Column = 0; Down = $false; Others = @{} }   # Others: tool name -> the same for its own skills
foreach ($t in $Tools) { $Sort.Others[$t.Name] = @{ Column = 0; Down = $false } }   # every list starts on name, A to Z
$Cache = @{ Others = $null }

function Get-Arrow([bool]$Down) { if ($Down) { '  ' + [char]0x25BC } else { '  ' + [char]0x25B2 } }

function Set-ListWidths {
    if ($list.Columns.Count -lt 4) { return }   # the window is closing
    $width = [Math]::Max(200, [int][Math]::Floor(($list.Width - 26 - $list.Columns[0].Width) / 3))
    foreach ($i in 1, 2, 3) { $list.Columns[$i].Width = $width }
}

function Set-ListOrder {
    $heads = @('Skill') + @($Tools | ForEach-Object { $_.Name + ':  ' + (Join-Path $_.Root 'skills') })   # where it copies to
    for ($i = 0; $i -lt $heads.Count; $i++) {
        if ($i -eq $Sort.Column) { $heads[$i] += Get-Arrow $Sort.Down }
        $list.Columns[$i].Text = $heads[$i]
    }
    $column = $Sort.Column
    $rows = @($list.Items | Sort-Object @{ Expression = { $_.SubItems[$column].Text }; Descending = $Sort.Down }, @{ Expression = { $_.Text }; Descending = ($Sort.Down -and $column -eq 0) })
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($row in $rows) { [void]$list.Items.Add($row) }
    } finally { $list.EndUpdate() }
}

# The source columns share the room that the name columns leave.
function Set-OtherWidths {
    if ($other.Columns.Count -lt 6) { return }   # the window is closing
    $names = 0
    foreach ($i in 0, 2, 4) { $names += $other.Columns[$i].Width }
    $width = [Math]::Max(155, [int][Math]::Floor(($other.Width - 26 - $names) / 3))
    foreach ($i in 1, 3, 5) { $other.Columns[$i].Width = $width }
}

function Show-Others {
    $other.BeginUpdate()
    try {
        $other.Items.Clear()
        if ($null -eq $Cache.Others) { $Cache.Others = @(Get-OtherSkills) }   # read again by Refresh
        $all = $Cache.Others
        $builtIn = @($all | Where-Object { $BuiltInSources -contains $_.From })
        $showBuiltIn.Text = "Show built-in skills ($($builtIn.Count))"
        $showPlugins.Text = "Show plugins ($(@($all | Where-Object { $_.From -like '* plugin' }).Count))"
        $showAccount.Text = "Show claude.ai account ($(@($all | Where-Object { $_.From -eq 'claude.ai account' }).Count))"
        if (-not $showAccount.Checked) { $all = @($all | Where-Object { $_.From -ne 'claude.ai account' }) }
        if (-not $showPlugins.Checked) { $all = @($all | Where-Object { $_.From -notlike '* plugin' }) }
        if (-not $showBuiltIn.Checked) { $all = @($all | Where-Object { $BuiltInSources -notcontains $_.From }) }
        # Every tool is its own list, so the skills of different tools in one row have nothing to do with each other.
        $columns = @()
        $longest = 0
        for ($i = 0; $i -lt $Tools.Count; $i++) {
            $tool = $Tools[$i].Name
            $mine = @($all | Where-Object { $_.Tool -eq $tool })
            $cells = @(Get-OtherRows $mine)
            $arrows = @('', '')
            $by = $Sort.Others[$tool]
            if ($by) {
                $arrows[$by.Column] = Get-Arrow $by.Down
                if ($by.Column -eq 0) { $cells = @($cells | Sort-Object Name -Descending:$by.Down) }
                else { $cells = @($cells | Sort-Object @{ Expression = { $_.From + $_.Folder }; Descending = $by.Down }, Name) }
            }
            $columns += , $cells
            $longest = [Math]::Max($longest, $cells.Count)
            $other.Columns[2 * $i].Text = "$tool ($(@($mine | Select-Object -ExpandProperty Name -Unique).Count))" + $arrows[0]
            $other.Columns[2 * $i + 1].Text = 'Source' + $arrows[1]
        }
        for ($n = 0; $n -lt $longest; $n++) {
            $row = New-Object System.Windows.Forms.ListViewItem
            $row.UseItemStyleForSubItems = $false
            for ($i = 0; $i -lt $columns.Count; $i++) {
                if ($i -eq 0) { $nameCell = $row.SubItems[0] } else { $nameCell = $row.SubItems.Add('') }
                $fromCell = $row.SubItems.Add('')
                $fromCell.ForeColor = [System.Drawing.Color]::DimGray
                if ($n -lt $columns[$i].Count) {
                    $c = $columns[$i][$n]
                    $nameCell.Text = $c.Name
                    $fromCell.Text = $c.From + ':  ' + $c.Folder.Replace($UserHome, '~')   # ~ is your user folder
                    $nameCell.Tag = $c.Tip
                    $fromCell.Tag = $c.From + ':  ' + $c.Folder
                }
            }
            [void]$other.Items.Add($row)
        }
        $otherTitle.Text = 'Other skills (only shown, never changed). Point at one for details.'
    } finally { $other.EndUpdate() }
}

# Keeps your ticks when it rebuilds the list. New rows start ticked.
function Show-Skills {
    $NoAccess.Clear()
    $Cache.Others = $null
    $off = @($list.Items | Where-Object { -not $_.Checked } | ForEach-Object { $_.Text })
    $list.BeginUpdate()
    try {
        $list.Items.Clear()
        foreach ($s in @(Get-Skills)) {
            $row = New-Object System.Windows.Forms.ListViewItem($s.Name)
            $row.UseItemStyleForSubItems = $false
            foreach ($t in $Tools) {
                $text = Get-Status $s $t
                $cell = $row.SubItems.Add($text)
                if ($text -eq 'Up to date') { $cell.ForeColor = [System.Drawing.Color]::Green }
                else { $cell.ForeColor = [System.Drawing.Color]::FromArgb(176, 88, 0) }
            }
            $row.Tag = $s
            $row.Checked = ($off -notcontains $s.Name)
            [void]$list.Items.Add($row)
        }
    } finally { $list.EndUpdate() }
    Set-ListOrder
    Show-Others
    Update-Status
    $lines = @(Get-Notices)
    $notice.Text = $lines -join "`r`n"
    $notice.Height = 8 + $notice.Font.Height * $lines.Count
    $notice.Visible = $lines.Count -gt 0
}

# Copies what is ticked; skills that are already up to date are left alone.
function Invoke-Copy {
    $result = [pscustomobject]@{ Copied = 0; Same = 0; Problems = @() }
    foreach ($row in @($list.Items | Where-Object { $_.Checked })) {
        foreach ($t in @($Tools | Where-Object { $_.Box.Checked })) {
            if ((Get-Status $row.Tag $t) -eq 'Up to date') { $result.Same++; continue }
            $why = Copy-Skill $row.Tag $t
            if ($why -eq '') { $result.Copied++ } else { $result.Problems += ($t.Name + ', ' + $row.Text + ': ' + $why) }
        }
    }
    return $result
}

function Invoke-Safe([scriptblock]$Action) {
    try { & $Action } catch {
        [void][System.Windows.Forms.MessageBox]::Show("Something went wrong:`r`n$($_.Exception.Message)", 'Copy skills', 'OK', 'Warning')
    }
}

$list.Add_ItemChecked({ Update-Status })
foreach ($box in $showAccount, $showPlugins, $showBuiltIn) { $box.Add_CheckedChanged({ Invoke-Safe { Show-Others } }) }
$other.Add_Resize({ Set-OtherWidths })
$list.Add_Resize({ Set-ListWidths })
$list.Add_ColumnClick({
    param($sender, $e)
    $Sort.Down = ($Sort.Column -eq $e.Column -and -not $Sort.Down)
    $Sort.Column = $e.Column
    Invoke-Safe { Set-ListOrder }
})
$other.Add_ColumnClick({
    param($sender, $e)
    $tool = $Tools[[int][Math]::Floor($e.Column / 2)].Name   # two columns per tool; the other tools keep their order
    $by = $Sort.Others[$tool]
    $column = $e.Column % 2
    $Sort.Others[$tool] = @{ Column = $column; Down = ($by -and $by.Column -eq $column -and -not $by.Down) }
    Invoke-Safe { Show-Others }
})

function Hide-Tip {
    $tipTimer.Stop()
    $Hover.Key = ''
    if ($tip.Visible) { $tip.Hide() }
}

# Under the row, or above it when the screen has no room there. It stays there until you leave the cell.
function Show-Tip {
    $cell = $other.RectangleToScreen($Hover.Cell)
    $area = [System.Windows.Forms.Screen]::FromRectangle($cell).WorkingArea
    $size = $tip.SizeFor($Hover.Text)
    $x = [Math]::Max($area.Left, [Math]::Min($cell.Left, $area.Right - $size.Width))
    $y = $cell.Bottom + 2
    if ($y + $size.Height -gt $area.Bottom) { $y = [Math]::Max($area.Top, $cell.Top - $size.Height - 2) }
    $tip.Text = $Hover.Text
    $tip.Bounds = New-Object System.Drawing.Rectangle($x, $y, $size.Width, $size.Height)
    $tip.Show()
}

$tipTimer.Add_Tick({ $tipTimer.Stop(); if ($Hover.Key) { Show-Tip } })
$other.Add_MouseMove({
    param($sender, $e)
    $hit = $other.HitTest($e.X, $e.Y)
    if (-not $hit.SubItem -or -not $hit.SubItem.Tag) { Hide-Tip; return }
    $cell = $hit.SubItem.Bounds
    $key = "$($cell.Left),$($cell.Top)"
    if ($key -eq $Hover.Key) { return }   # same cell: leave the box where it is
    Hide-Tip
    $Hover.Key = $key
    $Hover.Text = [string]$hit.SubItem.Tag
    $Hover.Cell = $cell
    $tipTimer.Start()
})
$other.Add_MouseLeave({ Hide-Tip })
$other.Add_MouseWheel({ Hide-Tip })
$form.Add_Deactivate({ Hide-Tip })
$btnAll.Add_Click({ foreach ($r in $list.Items) { $r.Checked = $true } })
$btnNone.Add_Click({ foreach ($r in $list.Items) { $r.Checked = $false } })
$btnRefresh.Add_Click({ Invoke-Safe { Show-Skills } })
$btnClose.Add_Click({ $form.Close() })
$btnCopy.Add_Click({
    Invoke-Safe {
        $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
        try {
            $r = Invoke-Copy
            Show-Skills
        } finally { $form.Cursor = [System.Windows.Forms.Cursors]::Default }
        $text = "$($r.Copied) copied, $($r.Same) already up to date."
        $icon = 'Information'
        if ($r.Problems.Count -gt 0) {
            $icon = 'Warning'
            $text += "`r`n`r`nNot copied:`r`n" + ($r.Problems -join "`r`n")
        } elseif ($r.Copied -gt 0) {
            $text += "`r`n`r`nIf a tool doesn't show the change, restart it."
        }
        [void][System.Windows.Forms.MessageBox]::Show($text, 'Copy skills', 'OK', $icon)
    }
})

$bold = New-Object System.Drawing.Font($list.Font, [System.Drawing.FontStyle]::Bold)
foreach ($l in $list, $other) { [SkillHeader]::SetFont($l, $bold) }
Set-ListWidths
Set-OtherWidths
Show-Skills

if ($Mode -eq 'selftest') {
    [void]$form.Handle; [void]$list.Handle
    if ($env:SKILLCOPY_SHOT) {
        $form.Show(); [System.Windows.Forms.Application]::DoEvents()
        $bmp = New-Object System.Drawing.Bitmap($form.Width, $form.Height)
        $form.DrawToBitmap($bmp, (New-Object System.Drawing.Rectangle(0, 0, $form.Width, $form.Height)))
        $bmp.Save($env:SKILLCOPY_SHOT); $form.Hide()
    }
    "before: $($status.Text)"
    "notices: $($notice.Text.Replace("`r`n", ' | '))"
    foreach ($box in $null, $showAccount, $showPlugins, $showBuiltIn) {
        if ($box) { $box.Checked = $false }
        "$(@($showAccount, $showPlugins, $showBuiltIn | ForEach-Object { "$($_.Text)=$($_.Checked)" }) -join ', '), rows: $($other.Items.Count), " + (@(0, 2, 4 | ForEach-Object { $other.Columns[$_].Text }) -join ', ')
        if ($box) { $box.Checked = $true }
    }
    foreach ($row in $other.Items) {
        if ($row.SubItems[3].Text -like 'Plugin:*') {
            "tip of '$($row.SubItems[2].Text)': " + ([string]$row.SubItems[2].Tag).Replace("`r`n", ' | ')
            break
        }
    }
    $r = Invoke-Copy
    Show-Skills
    "copied $($r.Copied), same $($r.Same), problems: $($r.Problems -join '; ')"
    $form.Dispose()
    exit 0
}

[void]$form.ShowDialog()
$form.Dispose()
exit 0
