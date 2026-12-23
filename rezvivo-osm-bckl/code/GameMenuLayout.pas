unit GameMenuLayout;
{$mode objfpc}{$H+}
interface
type
  TMenuLayout = record
    Compact,BottomNavigation,Footer: Boolean;
    NavigationWidth, PageLeft, HeaderHeight, BottomHeight, Margin: Single;
  end;
function MenuLayout(Width, Height: Single; TouchDevice, Session: Boolean): TMenuLayout;
function MenuInterfaceScale(Width, Height, Dpi, Preference: Single; TouchDevice: Boolean): Single;
implementation
uses Math;
function MenuInterfaceScale(Width, Height, Dpi, Preference: Single; TouchDevice: Boolean): Single;
begin
  { Do not squeeze a desktop canvas into a phone or a small window.
    Text stays legible; layout and scrolling handle the available space. }
  if TouchDevice then Result:=EnsureRange(Dpi/160,1.0,8.0)
  else Result:=EnsureRange(Dpi/96,1.0,8.0);
  Result:=Result*EnsureRange(Preference,1.0,1.5);
end;
function MenuLayout(Width, Height: Single; TouchDevice, Session: Boolean): TMenuLayout;
begin
  Result:=Default(TMenuLayout);
  Result.Compact:=(Width<1040)or(Height<640);
  Result.BottomNavigation:=not Session and ((Width<550)or((Width<900)and(Height>540)))
    and not ((Width>=360)and(Height<326)and(Width>Height*1.35));
  Result.Footer:=not Session and not Result.BottomNavigation and (Height>=600);
  Result.Margin:=EnsureRange(Width*0.044,10.0,66.0);
  Result.NavigationWidth:=Min(Width,Min(444,Max(230,Width-32)));
  if Session or(Height<490)then Result.HeaderHeight:=54
  else if Result.Compact then Result.HeaderHeight:=62
  else Result.HeaderHeight:=Min(80,Round(Height*0.09));
  if Result.BottomNavigation then Result.BottomHeight:=60
  else if Result.Footer then Result.BottomHeight:=Min(66,Round(Height*0.073));
  if TouchDevice then Result.HeaderHeight:=Max(Result.HeaderHeight,56);
end;
end.
