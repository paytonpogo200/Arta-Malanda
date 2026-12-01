$ErrorActionPreference = 'Stop'
$project = Split-Path -Parent $PSScriptRoot
$files = Join-Path $project 'outputs/workbook-tests'
$excel = New-Object -ComObject Excel.Application
try {
  $excel.Visible = $false
  $excel.DisplayAlerts = $false
  $excel.EnableEvents = $false
  $excel.AutomationSecurity = 3
  foreach ($name in @('standard.xlsx', 'expanded.xlsx')) {
    $workbook = $excel.Workbooks.Open((Join-Path $files $name), 0, $true)
    try {
      $excel.CalculateFullRebuild()
      $generator = $workbook.Worksheets.Item('Generator')
      $helper = $workbook.Worksheets.Item('Roll Helper')
      $names = for ($i=1; $i -le $workbook.Worksheets.Count; $i++) { $workbook.Worksheets.Item($i).Name }
      if (($names -join '|') -ne 'Loot Table|Generator|Roll Helper|Settings|Item Details') {
        throw "$name has unexpected worksheets."
      }
      foreach ($cell in @('B1','B2','B3','B4','F1')) {
        if ($generator.Range($cell).Validation.Formula1 -notlike '*Settings*') {
          throw "The dropdown at $cell is missing in $name."
        }
      }
      $roll = $generator.Range('B9').Text
      $qty = $generator.Range('C9').Text
      if (!$roll -or $roll -match '^#' -or !$qty -or $qty -match '^#') {
        throw "$name did not calculate a valid loot result: $roll ($qty)."
      }
      if ($name -eq 'expanded.xlsx' -and ($roll -ne 'Extra 99' -or $helper.Range('N266').Formula -notlike '=IF*' -or $generator.Range('C9').Value2 -ne 0.5)) {
        throw 'The exclusive half-unit test entry on row 266 did not roll correctly.'
      }
      if ($name -eq 'standard.xlsx') {
        $workbook.SaveCopyAs((Join-Path $files 'excel-resaved.xlsx'))
      }
      "$name passed in desktop Excel: '$roll' x $qty; all five dropdowns survived."
    } finally { $workbook.Close($false) }
  }
} finally {
  $excel.Quit()
  [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel)
}
