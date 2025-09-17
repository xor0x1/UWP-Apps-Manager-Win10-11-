
<#
  UWP Apps Manager — удаление/восстановление предустановленных UWP-приложений Windows 10/11.
  • Только для ТЕКУЩЕГО пользователя
  • Режимы: Удаление / Восстановление.
#>

[CmdletBinding()]
param()

# --- Проверка прав администратора и автоперезапуск с повышением прав ---
try {
    $curr = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($curr)
    $isAdmin = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch {
    $isAdmin = $false
}

# Путь текущего скрипта
if (-not $PSCommandPath) { $PSCommandPath = $MyInvocation.MyCommand.Path }

# Гарантируем STA (для WPF)
try {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
        $argsList = @('-NoProfile','-ExecutionPolicy','Bypass','-STA')
        if ($PSCommandPath) { $argsList += @('-File',$PSCommandPath) }
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argsList -Verb RunAs | Out-Null
        exit
    }
} catch {}

if (-not $isAdmin) {
    $psi = @("-NoProfile","-ExecutionPolicy","Bypass","-STA")
    if ($PSCommandPath) { $psi += @("-File",$PSCommandPath) }
    Start-Process -FilePath "powershell.exe" -ArgumentList $psi -Verb RunAs | Out-Null
    exit
}

# --- Подгружаем WPF ---
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase | Out-Null

# --- Список пакетов ---
$Apps = @(
    @{
        Category = 'Xbox / Игры'
        Items    = @(
            @{ Title='Xbox (GamingApp)';                   Pattern='Microsoft.GamingApp';                 Default=$true }
            @{ Title='Xbox Game Bar (Игровая панель)';     Pattern='Microsoft.XboxGamingOverlay';         Default=$true }
            @{ Title='Xbox Speech to Text';                Pattern='Microsoft.XboxSpeechToTextOverlay';   Default=$false }
            @{ Title='Xbox Game Callable UI (может требоваться для игр)'; Pattern='Microsoft.XboxGameCallableUI'; Default=$false }
            @{ Title='Xbox Identity Provider (авторизация Xbox/Store в играх)'; Pattern='Microsoft.XboxIdentityProvider'; Default=$false }
        )
    },
    @{
        Category = 'Медиа и развлечения'
        Items    = @(
            @{ Title='Музыка Groove (ZuneMusic)';          Pattern='Microsoft.ZuneMusic';                 Default=$true }
            @{ Title='Фильмы и ТВ (ZuneVideo)';            Pattern='Microsoft.ZuneVideo';                 Default=$true }
            @{ Title='Clipchamp (видеомонтаж)';            Pattern='Clipchamp.Clipchamp';                 Default=$true }
            @{ Title='Диктофон';                           Pattern='Microsoft.WindowsSoundRecorder';      Default=$false }
            @{ Title='Microsoft Solitaire Collection';     Pattern='Microsoft.MicrosoftSolitaireCollection'; Default=$false }
        )
    },
    @{
        Category = '3D / Mixed Reality'
        Items    = @(
            @{ Title='Средство просмотра 3D';               Pattern='Microsoft.Microsoft3DViewer';        Default=$true }
            @{ Title='Печать 3D';                           Pattern='Microsoft.Print3D';                  Default=$true }
            @{ Title='Портал смешанной реальности';         Pattern='Microsoft.MixedReality.Portal';      Default=$true }
        )
    },
    @{
        Category = 'Системные дополнения'
        Items    = @(
            @{ Title='Справка (Get Help)';                 Pattern='Microsoft.GetHelp';                  Default=$false }
            @{ Title='Советы (Get Started/Tips)';          Pattern='Microsoft.Getstarted';               Default=$true }
            @{ Title='Связь с телефоном (Phone Link)';     Pattern='Microsoft.YourPhone';                Default=$false }
            @{ Title='Люди (People)';                      Pattern='Microsoft.People';                   Default=$true }
            @{ Title='Доска Microsoft Whiteboard';         Pattern='Microsoft.Whiteboard';               Default=$true }
            @{ Title='Power Automate Desktop';              Pattern='Microsoft.PowerAutomateDesktop';     Default=$false }
            @{ Title='Центр отзывов';                      Pattern='Microsoft.WindowsFeedbackHub';       Default=$true }
            @{ Title='Office Hub';                         Pattern='Microsoft.MicrosoftOfficeHub';       Default=$true }
            @{ Title='OneConnect (мобильные планы)';       Pattern='Microsoft.OneConnect';               Default=$true }
            @{ Title='Cortana (устар.)';                   Pattern='Microsoft.549981C3F5F10';            Default=$true }
            @{ Title='Карты';                              Pattern='Microsoft.WindowsMaps';              Default=$true }
            @{ Title='Задачи (To Do)';                     Pattern='Microsoft.Todos';                    Default=$false }
        )
    },
    @{
        Category = 'Приложения Bing'
        Items    = @(
            @{ Title='Погода';                              Pattern='Microsoft.BingWeather';              Default=$true }
            @{ Title='Новости';                             Pattern='Microsoft.BingNews';                 Default=$true }
            @{ Title='Спорт';                               Pattern='Microsoft.BingSports';               Default=$true }
            @{ Title='Финансы';                             Pattern='Microsoft.BingFinance';              Default=$true }
        )
    },
    @{
        Category = 'Сторонние / OEM (если предустановлены)'
        Items    = @(
            @{ Title='Spotify';                             Pattern='SpotifyAB.SpotifyMusic';             Default=$false }
            @{ Title='Candy Crush и т.п.';                  Pattern='king.com.*';                         Default=$true }
            @{ Title='Facebook';                            Pattern='Facebook.Facebook';                  Default=$false }
            @{ Title='Twitter';                             Pattern='Twitter.Twitter';                    Default=$false }
            @{ Title='TikTok';                              Pattern='BytedancePte.Ltd.TikTok';            Default=$true }
            @{ Title='Netflix';                             Pattern='Netflix*';                           Default=$false }
            @{ Title='Disney+';                             Pattern='Disney*';                            Default=$false }
            @{ Title='Duolingo';                            Pattern='Duolingo-LearnLanguagesForFree';     Default=$false }
            @{ Title='Pandora';                             Pattern='PandoraMediaInc.*';                  Default=$false }
            @{ Title='Eclipse Manager (оЕМ)';               Pattern='EclipseManager';                     Default=$false }
        )
    }
)

# Защищённые пакеты (никогда не удалять)
$Protected = @(
    'Microsoft.WindowsStore',
    'Microsoft.StorePurchaseApp',
    'Microsoft.DesktopAppInstaller',
    'Microsoft.VCLibs*',
    'Microsoft.NET.Native.*',
    'Microsoft.UI.Xaml.*',
    'Microsoft.Services.Store.Engagement'
)

# --- Вспомогательные функции ---

# ТОЛЬКО текущий пользователь
$script:PresenceCache = @{}
function Test-Present {
    param([string]$Pattern)
    if ($script:PresenceCache.ContainsKey($Pattern)) {
        return [bool]$script:PresenceCache[$Pattern]
    }
    $present = [bool](Get-AppxPackage -Name $Pattern -ErrorAction SilentlyContinue | Select-Object -First 1)
    $script:PresenceCache[$Pattern] = $present
    return $present
}

function Is-ProtectedPattern {
    param([string]$Pattern)
    return $Protected | Where-Object { $Pattern -like $_ } | ForEach-Object { $true } | Select-Object -First 1
}

# Установка через winget или открытие MS Store
function Install-Pattern {
    param([string]$Pattern,[string]$Title)

    $wg = Get-Command winget -ErrorAction SilentlyContinue
    if ($wg) {
        try {
            $args = @('install','--source','msstore','--exact','--id', $Pattern,'--accept-package-agreements','--accept-source-agreements')
            $p = Start-Process -FilePath $wg.Source -ArgumentList $args -PassThru -WindowStyle Hidden
            $p.WaitForExit()
            if ($p.ExitCode -eq 0) { Write-Log "  Установлено через winget ($Pattern)"; return }
            Write-Log "  winget: код $($p.ExitCode) — пробую поиск по названию..."
            $out = & $wg.Source search --source msstore --name $Title 2>$null
            $line = ($out -split "`r?`n" | Where-Object {$_ -and ($_ -notmatch '^(Имя|Name)\s+\S+') } | Select-Object -First 1)
            if ($line) {
                $id = ($line -split '\s{2,}')[-1]
                if ($id) {
                    $p2 = Start-Process -FilePath $wg.Source -ArgumentList @('install','--source','msstore','--exact','--id', $id,'--accept-package-agreements','--accept-source-agreements') -PassThru -WindowStyle Hidden
                    $p2.WaitForExit()
                    if ($p2.ExitCode -eq 0) { Write-Log "  Установлено через winget ($id)"; return }
                    Write-Log "  winget: код $($p2.ExitCode) для $id"
                }
            }
        } catch {
            Write-Log "  winget: ошибка — $($_.Exception.Message)"
        }
    } else {
        Write-Log "winget не найден."
    }

    # Microsoft Store
    if ($Pattern -like 'Microsoft.*') {
        $pfn = $Pattern + '_8wekyb3d8bbwe'
        $uri = "ms-windows-store://pdp/?PFN=$pfn"
        Start-Process $uri | Out-Null
        Write-Log "  Открыл страницу Store: $pfn"
    } else {
        $q = [Uri]::EscapeDataString($Title)
        $uri = "ms-windows-store://search/?query=$q"
        Start-Process $uri | Out-Null
        Write-Log "  Открыл поиск Store: $Title"
    }
}

# --- Разметка WPF ---
$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="UWP Apps Manager (Win10/11)" Height="780" Width="1100"
        WindowStartupLocation="CenterScreen" Background="#FAFAFA">
  <Grid Margin="14">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="220"/>
    </Grid.RowDefinitions>

    <!-- Header -->
    <Border Grid.Row="0" Background="White" CornerRadius="8" Padding="10" BorderBrush="#DDD" BorderThickness="1">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="Auto"/>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>

        <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Grid.Column="0" >
          <TextBlock Text="Режим:" VerticalAlignment="Center" Margin="0,0,8,0" FontWeight="SemiBold"/>
          <RadioButton x:Name="ModeRemove" Content="Удаление" IsChecked="True" Margin="0,0,10,0"/>
          <RadioButton x:Name="ModeRestore" Content="Восстановление"/>
          <!-- заменили Separator на Border, чтобы избежать ошибки Orientation -->
          <Border Width="1" Height="20" Margin="12,0,12,0" Background="#EEE"/>
          <CheckBox x:Name="OnlyRelevant" Content="Показывать только подходящие" IsChecked="True" />
        </StackPanel>

       

        <StackPanel Grid.Column="2" Orientation="Horizontal" HorizontalAlignment="Right">
          <Button x:Name="ScanBtn" Content="Обновить список" Margin="0,0,8,0" Padding="14,6"/>
          <Button x:Name="SelectAllBtn" Content="Выделить всё" Margin="0,0,8,0" Padding="14,6"/>
          <Button x:Name="ClearBtn" Content="Снять выделение" Margin="0,0,8,0" Padding="14,6"/>
          <Button x:Name="RunBtn" Content="Удалить выбранные" Padding="14,6"/>
        </StackPanel>
      </Grid>
    </Border>

    <!-- Content -->
    <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" Margin="0,10,0,10">
      <WrapPanel x:Name="ListPanel" ItemWidth="800" />
    </ScrollViewer>

    <!-- Log -->
    <Border Grid.Row="2" Background="White" CornerRadius="8" Padding="10" BorderBrush="#DDD" BorderThickness="1">
      <Grid>
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
        </Grid.RowDefinitions>
        <TextBlock Text="Лог" FontWeight="Bold" Margin="0,0,0,6"/>
        <TextBox x:Name="LogBox" Grid.Row="1" FontFamily="Consolas" FontSize="12"
                 AcceptsReturn="True" VerticalScrollBarVisibility="Auto" Background="#FBFBFB"
                 IsReadOnly="True" TextWrapping="Wrap"/>
      </Grid>
    </Border>
  </Grid>
</Window>
"@

# Загружаем XAML
$Window      = [Windows.Markup.XamlReader]::Parse($xaml)
$ModeRemove  = $Window.FindName('ModeRemove')
$ModeRestore = $Window.FindName('ModeRestore')
$OnlyRelevant= $Window.FindName('OnlyRelevant')
$ScanBtn     = $Window.FindName('ScanBtn')
$SelectAllBtn= $Window.FindName('SelectAllBtn')
$ClearBtn    = $Window.FindName('ClearBtn')
$RunBtn      = $Window.FindName('RunBtn')
$ListPanel   = $Window.FindName('ListPanel')
$LogBox      = $Window.FindName('LogBox')

function Write-Log([string]$Text) { $LogBox.AppendText("$Text`r`n"); $LogBox.ScrollToEnd() }

# Построение карточки категории
function New-CategoryCard {
    param([string]$Title)
    $card = New-Object System.Windows.Controls.Border
    $card.CornerRadius = 8
    $card.Margin = '0,0,10,10'
    $card.Padding = '10'
    $card.Background = [Windows.Media.Brushes]::White
    $card.BorderBrush = (New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb(221,221,221)))
    $card.BorderThickness = 1

    $stack = New-Object System.Windows.Controls.StackPanel
    $titleBlock = New-Object System.Windows.Controls.TextBlock
    $titleBlock.Text = $Title
    $titleBlock.FontWeight = 'Bold'
    $titleBlock.FontSize = 14
    $titleBlock.Margin = '0,0,0,4'
    $null = $stack.Children.Add($titleBlock)

    $null = $card.Child = $stack
    return @($card,$stack)
}

# --- Построение списка чекбоксов ---
$script:CheckBoxes = @()
function Build-List {
    $ListPanel.Children.Clear()
    $script:CheckBoxes = @()
    $script:PresenceCache = @{}   # сброс кеша при новом сканировании

    $removeMode = $ModeRemove.IsChecked
    $OnlyRelevant.Content = if ($removeMode) { "Показывать только установленные" } else { "Показывать только отсутствующие" }
    $RunBtn.Content       = if ($removeMode) { "Удалить выбранные" } else { "Установить выбранные" }

    foreach ($group in $Apps) {
        $pair = New-CategoryCard -Title $group.Category
        $card = $pair[0]; $stack = $pair[1]

        foreach ($item in $group.Items) {
            $present = Test-Present -Pattern $item.Pattern

            if ($OnlyRelevant.IsChecked) {
                if ($removeMode -and -not $present) { continue }
                if (-not $removeMode -and $present) { continue }
            }

            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Content   = "{0}   [{1}]" -f $item.Title, $item.Pattern
            $cb.Tag       = $item.Pattern
            $cb.Margin    = '6,2,0,2'
            $cb.IsEnabled = if ($removeMode) { $present } else { -not $present }
            $cb.IsChecked = if ($removeMode) { if ($present){ [bool]$item.Default } else { $false } } else { -not $present }

            if ($group.Category -like '*Риск*' -and $removeMode -and $present) {
                $cb.Foreground = [System.Windows.Media.Brushes]::Tomato
            }
            if (($removeMode -and -not $present) -or ((-not $removeMode) -and $present)) {
                $cb.Foreground = [System.Windows.Media.Brushes]::Gray
            }

            $null = $stack.Children.Add($cb)
            $script:CheckBoxes += $cb
        }

        $null = $ListPanel.Children.Add($card)
    }
}

# Переключение режима/кнопки
$ModeRemove.Add_Checked({ Build-List })
$ModeRestore.Add_Checked({ Build-List })
$SelectAllBtn.Add_Click({ $script:CheckBoxes | Where-Object { $_.IsEnabled } | ForEach-Object { $_.IsChecked = $true } })
$ClearBtn.Add_Click({ $script:CheckBoxes | Where-Object { $_.IsEnabled } | ForEach-Object { $_.IsChecked = $false } })
$ScanBtn.Add_Click({ Build-List })

# Удаление (только текущий пользователь)
function Remove-Pattern {
    param([string]$Pattern)
    if (Is-ProtectedPattern -Pattern $Pattern) { Write-Log "SKIP (защищено): $Pattern"; return }
    if (-not (Test-Present -Pattern $Pattern)) { Write-Log "SKIP (не найдено): $Pattern"; return }
    Write-Log "Удаляю: $Pattern"
    Get-AppxPackage -Name $Pattern -ErrorAction SilentlyContinue | Remove-AppxPackage -ErrorAction SilentlyContinue
}

# Запуск
$RunBtn.Add_Click({
    $removeMode = $ModeRemove.IsChecked
    $sel = $script:CheckBoxes | Where-Object { $_.IsEnabled -and $_.IsChecked }
    if (-not $sel) { [System.Windows.MessageBox]::Show("Ничего не выбрано","UWP Apps Manager") | Out-Null; return }

    if ($removeMode) {
        Write-Log ("Удаление: выбрано {0}" -f $sel.Count)
        foreach ($cb in $sel) { Remove-Pattern -Pattern ([string]$cb.Tag) }
        Write-Log "Готово. Возможно потребуется перезагрузка."
    } else {
        Write-Log ("Восстановление: выбрано {0}" -f $sel.Count)
        foreach ($cb in $sel) {
            $title = ($cb.Content -as [string]) -replace '\s+\[.*$',''
            Install-Pattern -Pattern ([string]$cb.Tag) -Title $title
        }
        Write-Log "Если открылся Microsoft Store — нажмите 'Установить'."
    }
})

# --- Первичное построение и запуск окна ---
Build-List
$null = $Window.ShowDialog()
