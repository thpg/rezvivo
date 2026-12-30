{ Net width from the road edge to the outer rail, including the chain
  and pylon strip. 38.5 m overall less two lane groups of 10.5 + 13.8 m. }
function GardenRingPavement(Id:Int64):Single;
begin
  case Id of
    538432987,538432984: Result:=7.10;
    else Result:=0;
  end;
end;

{ Garden Ring, Moscow. Baked elevations for long views along the roadway.
  All dimensions are visual approximations in metres, not surveyed drawings.
  Catalogue keys are ids of source outlines. Local fronts point at the street.
  A photo-traced face or an explicit passage takes precedence over a preset. }

procedure GardenRingElevation(Id:Int64;var P:TStreetProfile);
begin
  case Id of
    { Krasnye Vorota, Sadovaya-Spasskaya and Zemlyanoy Val }
    32545680:begin
      P.SetFacade(ARCH_VERTICAL,$d2c3ad,$e2d7c3,3.8);
      P.SetPodium(31,93.9,115.2,0.3977,-0.9175);
    end;
    16386205:P.SetFacade(ARCH_RIBBON,$cfb39c,$b17761,2.4,ARCH_CURTAIN);
    42806671:P.SetFacade(ARCH_STONE,$c6bfb4,$ede4d6,3.54,ARCH_SHOP);
    52749593:P.SetFacade(ARCH_STONE,$d4c6a9,$f0e2d1,3.62,ARCH_SHOP);
    42806672:P.SetFacade(ARCH_ASHLAR,$edd69c,$efe1ce,3.43,0);
    37757057:begin
      P.SetFacade(ARCH_STONE,$d6a695,$ecdfc9,3.52,ARCH_SHOP);
      P.SetRelief(srOrder,0.69,-0.72,$bdad9a,2)
    end;
    143750430,42806675,11341180:
      P.SetFacade(ARCH_STONE,$d4c6a9,$e4dac3,3.35);
    10461930,10461931,10461932,10461933,10617168:
      P.SetFacade(ARCH_STONE,$e1cba5,$f1e4ce,3.34);
    10492246,10492248,10617167,45129971,45129970:
      P.SetFacade(ARCH_STONE,$d4b68f,$ece0ca,3.21);
    11341178:P.SetFacade(ARCH_STONE,$cfb69a,$e4d4bd,3.48);
    11341179:P.SetFacade(ARCH_STONE,$d4bc9b,$f1e3cc,3.48,ARCH_ARCADE);
    11339566:begin
      P.SetFacade(ARCH_STONE,$c7ad99,$ddcbb9,3.4,ARCH_SHOP);
      P.TwoStoreyBase:=True
    end;
    11339567:begin
      P.SetFacade(ARCH_STONE,$c9ac94,$e4d0b9,3.48,ARCH_SHOP);
      P.TwoStoreyBase:=True
    end;
    10492247:P.SetFacade(ARCH_STONE,$cda87f,$e4cda9,3.4);
    41084350,41084348,41084353,41084354,28226874:
      P.SetFacade(ARCH_STONE,$e0cba6,$eadec6,3.18);
    47713125,159393043:P.SetFacade(ARCH_RIBBON,$b4c8cf,$d1d1cb,2.5,ARCH_CURTAIN);
    41084349,261251444,41084306,41084307:
      P.SetFacade(ARCH_STONE,$dfc69e,$f0e2c7,3.15);
    481670044,53048053,53048052,53071749,481669986:
      P.SetFacade(ARCH_STONE,$cbb49a,$ded1ba,3.48);
    40859073,28258915,40859068,1120578,62405344:
      P.SetFacade(ARCH_STONE,$c0a485,$e0ceb4,3.62,ARCH_SHOP);
    53048050,53048051,38544287:
      P.SetFacade(ARCH_RESIDENTIAL,$cdb48a,$e4d3b9,3.46,ARCH_SHOP);
    38544288:P.SetFacade(ARCH_RESIDENTIAL,$918f86,$adaca5,3.08,ARCH_SHOP);
    29047098:begin
      P.SetFacade(ARCH_STONE,$b49e80,$d0bfa4,3.65,ARCH_ARCADE);
      P.SetPodium(32,67.98,26.91,0.9922,0.1243);
    end;
    53071745:P.SetFacade(ARCH_STONE,$e4c47f,$f2e7cb,3.6,ARCH_ASHLAR);
    1395638874:P.SetFacade(ARCH_RIBBON,$c5bdb1,$d7cec2,2.44,ARCH_CURTAIN);
    1395638876:P.SetFacade(ARCH_CURTAIN,$698ca3,$829aa8,2.41,ARCH_CURTAIN);
    1395638875:begin
      P.SetFacade(ARCH_CURTAIN,$53697b,$596d7f,3.73,ARCH_CURTAIN);
      P.SetPodium(10.49,86.17,10.98,0.987,-0.1607);
    end;
    27566774:begin
      P.SetFacade(ARCH_ARCADE,$cd9071,$dfc497,7.92,0);
      P.SetPodium(13.71,232.26,103.54,0.9645,-0.2639);
    end;
    1205157833:begin
      P.SetFacade(ARCH_CURTAIN,$51677b,$bbbfc1,3.7,ARCH_CURTAIN);
      P.SetPodium(20.76,61.92,165.18,0.9999,-0.0159);
    end;
    8782298:P.SetFacade(ARCH_STONE,$c5ae7f,$e3d4b8,3.54,ARCH_SHOP);
    { The two perpendicular slabs at 41 stand on separate retail wings. }
    7076478,7076483:begin
      P.SetFacade(ARCH_RESIDENTIAL,$cacac6,$e3ddd5,3.59,ARCH_ASHLAR);
      if Id=7076478 then P.SetPodium(48,159.07,12.86,0.9701,0.2426);
    end;
    7076479,7076481:P.SetFacade(ARCH_SHOP,$686462,$99948e,5.55,0);
    7078119:begin
      P.SetFacade(ARCH_STONE,$ceb380,$ece4cf,3.28,ARCH_ASHLAR);
      P.SetRelief(srOrder,0.9932,0.1167,$c1b399,2);
    end;
    430056476:P.SetFacade(ARCH_STONE,$cab18e,$e5dec9,3.24,ARCH_ASHLAR);
    17443835:P.SetFacade(ARCH_STONE,$cdb585,$eee3ca,3.48,ARCH_ASHLAR);
    40437978,131712713:
      P.SetFacade(ARCH_STONE,$d5c6b3,$e9ddc9,3.45);
    17443834:P.SetFacade(ARCH_STONE,$cdb894,$e5dac9,3.32,ARCH_ASHLAR);
    670822961:P.SetFacade(ARCH_CURTAIN,$415770,$6f879c,2.3,ARCH_CURTAIN);
    670829526:begin
      P.SetFacade(ARCH_CURTAIN,$354653,$d0ccc7,2.64,0);
      P.SetPodium(11.25,49.85,34.23,-0.9992,-0.0391);
    end;
    1840334,1840638:P.SetFacade(ARCH_STONE,$ceb181,$ebdaba,3.52,ARCH_SHOP);
    37769512:P.SetFacade(ARCH_STONE,$ba715e,$eddfcb,3.19,ARCH_ASHLAR);
    37769511,131386603:P.SetFacade(ARCH_STONE,$ccbe9f,$e4d7c3,3.48);
    37769465,37769447:P.SetFacade(ARCH_STONE,$c0ae8d,$e8dbbd,3.21,ARCH_ASHLAR);
    { Taganka, the embankment, Paveletskaya and Valovaya }
    43684287,39811014,594736734:P.SetFacade(ARCH_STONE,$cdb498,$e3d3b9,3.52);
    35983848:begin
      P.SetFacade(ARCH_CURTAIN,$a1b3ba,$cbc8bd,2.1,0);
      P.SetPodium(7,24.63,24.59,0.9782,0.2075)
    end;
    35983847:begin
      P.SetFacade(ARCH_CLADDING,$a7a196,$b8aba6,2.6,0);
      P.SetPodium(5,82.75,135.64,0.328,0.9447)
    end;
    20151769:begin
      P.SetFacade(ARCH_STONE,$bb806b,$d5a683,3.0,ARCH_SHOP);
      P.SetPodium(33.83,24.63,24.46,0.2586,0.966)
    end;
    20151770,223013520:P.SetFacade(ARCH_RESIDENTIAL,$b07965,$c0937e,3.25,ARCH_SHOP);
    950755102:begin
      P.SetFacade(ARCH_VERTICAL,$d2af83,$efd1a1,3.67,ARCH_ARCADE);
      P.SetPodium(63.3,45.08,46.56,0.8064,0.5913)
    end;
    9903335:begin
      P.SetFacade(ARCH_STONE,$cda779,$eaceab,3.52,ARCH_SHOP);
      P.Plinth:=$8a5847;
      P.SetPodium(43,90.55,20.28,0.1832,0.9831)
    end;
    11326378,11326385:P.SetFacade(ARCH_CURTAIN,$91a0a9,$c4d2d7,2.2,0);
    11326384:P.SetFacade(ARCH_RIBBON,$abbcc2,$cfd2cd,2.34,ARCH_CURTAIN);
    61597535,45112489,19747357,11326402,11326403:
      P.SetFacade(ARCH_STONE,$cbbba8,$e5dccd,3.34,ARCH_SHOP);
    52105025,143207980,52105024,48288333,53830886,156291411,53830889:
      P.SetFacade(ARCH_STONE,$cdb498,$dec9b3,3.37,ARCH_SHOP);
    12811683,12811684,12811685,12811686:begin
      P.SetFacade(ARCH_VERTICAL,$d1ae81,$e5c097,3.62,ARCH_ARCADE);
      P.Plinth:=$925f49
    end;
    39578446:P.SetFacade(ARCH_RESIDENTIAL,$c4b498,$ddd8c6,3.24,ARCH_SHOP);
    11326388,155998610:P.SetFacade(ARCH_RESIDENTIAL,$b16c54,$aab2b8,3.48,ARCH_CURTAIN);
    1445732469:P.SetFacade(ARCH_FINS,$bba28a,$e4d7b8,3.1,ARCH_CURTAIN);
    61597530,48289029,48289017:P.SetFacade(ARCH_RESIDENTIAL,$c7b6a0,$e0cba9,3.75);
    12811687,39690166:begin
      P.SetFacade(ARCH_VERTICAL,$cfa975,$eed5aa,3.75,ARCH_ARCADE);
      P.Plinth:=$905442
    end;
    53830808,53830822,53816205:P.SetFacade(ARCH_RESIDENTIAL,$c1b09c,$ddd0bf,3.56);
    53816167:P.SetFacade(ARCH_FINS,$b8c2c6,$e3dcc7,3.6,ARCH_CURTAIN);
    97992224:P.SetFacade(ARCH_CURTAIN,$81939c,$bac2ca,2.25,ARCH_CURTAIN);
    { Zubovsky and Smolensky boulevards }
    6913370,6913376,6913371,6913344,6913343,6913377,6913378:
      P.SetFacade(ARCH_STONE,$c7af91,$daceb5,3.4,ARCH_SHOP);
    6913335:begin
      P.SetFacade(ARCH_STONE,$d1c7b0,$e4d7b8,4.4,0);
      P.Ceremonial:=True
    end;
    3106811,3106812:P.SetFacade(ARCH_ALCOVE,$c7bca1,$e4d7b8,4.4,0);
    45463594:begin
      P.SetFacade(ARCH_CURTAIN,$849fac,$485766,2.3,ARCH_SHOP);
      P.SetPodium(4.5,29.71,25.08,-0.8575,-0.5145);
    end;
    16469027:begin
      P.SetFacade(ARCH_STONE,$dacdb8,$f0e2d4,3.78,ARCH_ASHLAR);
      P.SetRelief(srOrder,0.4953,-0.8687,$a8a398,3);
    end;
    45404891:begin
      P.SetFacade(ARCH_RESIDENTIAL,$dbc9a7,$e9dcc6,3.4,ARCH_ASHLAR);
      P.SetRelief(srBalconies,-0.5167,0.8561,$98917f,4);
    end;
    45404892:begin
      P.SetFacade(ARCH_STONE,$d4c3a9,$e8dbbd,3.3,ARCH_ASHLAR);
      P.SetRelief(srLoggias,-0.5225,0.8526,$9b8c76,3);
    end;
    45463590,39646432,45463589:P.SetFacade(ARCH_STONE,$dec9af,$e5dccd,3.2);
    361992:P.SetFacade(ARCH_RIBBON,$c5c6c0,$e5e4d9,2.57,ARCH_CURTAIN);
    412016684,47511757,47511750,36852895,101704824,36852896:
      P.SetFacade(ARCH_STONE,$d0b38b,$e3ceb0,3.27);
    952713423,104202025:P.SetFacade(ARCH_FINS,$afbdc0,$e1ddce,3.84,ARCH_CURTAIN);
    47623851,47625080,17682457,17682467,47218702,307789889,7303365:
      P.SetFacade(ARCH_STONE,$d2be9f,$e4dac5,3.19,ARCH_SHOP);
    39645528:P.SetFacade(ARCH_RESIDENTIAL,$c5b495,$d5c9b3,3.52,ARCH_SHOP);
    86412526,47186479,7164365,1420998,1386053,7302607:
      P.SetFacade(ARCH_STONE,$cdb898,$e3d2b9,3.47,ARCH_SHOP);
    5491495:begin
      P.SetFacade(ARCH_CLADDING,$b8ac99,$756e5e,1.3,0);
      P.SetPodium(4.0,2.59,3.15,0.697,-0.717);
    end;
    16682983:begin
      P.SetFacade(ARCH_CLADDING,$beb6ad,$d9d4ca,3.15,0);
      P.SetPodium(16.2,71.94,50.36,0.7218,0.6921)
    end;
    { Museum of Moscow. A door and fanlight on each short end and
      three on the long side. No residential windows on the halls. }
    6011325,6011326,6011327:P.SetHall(14.55,4.35,29.3,$ccc8bf,$e5e2dc,$aea49a);
    1777729:begin
      P.SetFacade(ARCH_STONE,$bacfda,$efe9df,3.54,ARCH_ASHLAR);
      P.SetRelief(srOrder,0.4803,-0.8771,$96a5a9,2);
      P.SetPodium(16.74,67.37,53.65,0.4803,-0.8771);
    end;
    45463075,45463592,6405114:P.SetFacade(ARCH_STONE,$d9c6a2,$eadac0,3.8,ARCH_SHOP);
    16374693:begin
      P.SetFacade(ARCH_ASHLAR,$c6d2d7,$eaeaec,4.63,0);
      P.SetPodium(11.9,174.87,88.92,0.1837,-0.983)
    end;
    1427127,1427122:P.SetFacade(ARCH_VERTICAL,$d2c2a8,$f1ebdb,3.79,ARCH_SHOP);
    129496253,36358868,36358869:P.SetFacade(ARCH_STONE,$dcc2a5,$e8dbcc,3.66,ARCH_SHOP);
    32113493,45903964:P.SetFacade(ARCH_RESIDENTIAL,$c8af97,$e3d2c1,3.67,ARCH_SHOP);
    16682984:P.SetFacade(ARCH_STONE,$cfbea8,$e7ddcc,4.4,ARCH_ASHLAR);
    { Surveyed balcony patterns and offsets from the active knowledge files. }
    17682463:P.SetFacade(ARCH_RESIDENTIAL,$b2a7a0,$d2c8bc,3.2,ARCH_SHOP);
    8611899:P.SetFacade(ARCH_RESIDENTIAL,$c7c7bf,$d4cfc5,2.1,ARCH_SHOP);
    102747706:P.SetFacade(ARCH_STONE,$bda38b,$dbc8b2,3.55);
    45463570:P.SetFacade(ARCH_STONE,$decb94,$eee3ca,3.85);
    45463575:P.SetFacade(ARCH_STONE,$d6d0b0,$e8dbbd,3.5);
    47513223:P.SetFacade(ARCH_STONE,$dec985,$efdfc3,3.75);
    47513235:P.SetFacade(ARCH_STONE,$c8b28e,$af906e,3.73,ARCH_SHOP);
    47625595:P.SetFacade(ARCH_STONE,$cfaf76,$ebdaba,3.7);
    86412531:P.SetFacade(ARCH_STONE,$b49a73,$d1bd9b,3.6,ARCH_SHOP);
    3881262:begin
      P.SetFacade(ARCH_VERTICAL,$d2c5ad,$eadfc8,3.77);
      P.SetPodium(31,217,136.3,0.9703,-0.2419);
    end;
    10899404,10899399,32783698:P.SetFacade(ARCH_RIBBON,$c5c7c1,$dadbd6,2.65,0);
    160318329:P.SetFacade(ARCH_RESIDENTIAL,$c8af80,$e5d6b7,3.55,ARCH_SHOP);
    210470817:begin
      P.SetFacade(ARCH_STONE,$e5d8c6,$f3e8d8,3.15,ARCH_ARCADE);
      P.SetPodium(13.13,72.7,108.2,-0.9998,0.0220);
    end;
    292180531:begin
      P.SetFacade(ARCH_STONE,$d4cabe,$e4ddd2,3.18,ARCH_SHOP);
      P.SetPodium(13.45,58.7,112.2,-0.9996,0.0268);
    end;
    160318331,98207080,47186447:P.SetFacade(ARCH_STONE,$cab9a2,$d7ccb7,3.32);
    37447149:begin
      P.SetFacade(ARCH_FINS,$b5a68e,$dcc7a5,4.2,ARCH_CURTAIN);
      P.SetPodium(19.2,267.1,126.5,0.9969,0.079);
    end;
    { Kudrinskaya Square, Sadovaya-Kudrinskaya and Bolshaya Sadovaya }
    3556055:begin
      P.SetFacade(ARCH_STONE,$dfceb3,$eee4cb,3.58);
      P.SetPodium(39,109.4,85.3,-0.948,-0.3183);
    end;
    52106125:P.SetFacade(ARCH_STONE,$e1dbcb,$f2ecdc,3.4,ARCH_SHOP);
    52106131:begin
      P.SetFacade(ARCH_STONE,$ba8e78,$d5b29d,3.48);
      P.TwoStoreyBase:=True; P.PassageRise:=0.64
    end;
    632582022:begin
      P.SetFacade(ARCH_STONE,$d4c8ad,$ebe1ca,3.32,ARCH_SHOP);
      P.TwoStoreyBase:=True
    end;
    52106137,52917409:
      P.SetFacade(ARCH_STONE,$b89579,$d6b895,3.31);
    32113449,52909890,3596811,3596809,46965711,9941129:
      P.SetFacade(ARCH_STONE,$d9cdb9,$eee3ce,3.21,ARCH_ARCADE);
    32113444,52582020,16682989,32113437:
      P.SetFacade(ARCH_STONE,$d9bc8b,$eee2c9,3.26);
    2142863:begin
      P.SetFacade(ARCH_VERTICAL,$d2af77,$f1e4c9,3.26,ARCH_ARCADE);
      P.SetPodium(28,107.8,90.9,-0.7914,-0.6112);
    end;
    { The three residential towers and the Oruzheyny complex }
    1427117,1427130,1427107:P.SetFacade(ARCH_RIBBON,$bfbeb3,$e0ddd4,2.84,0);
    2139294:begin
      P.SetFacade(ARCH_FINS,$9ba9b1,$dfd8c6,3.66,ARCH_CURTAIN);
      P.SetPodium(22,132.4,88,-0.205,-0.9788);
    end;
    1421034,31951019,84752786,210508758,31951007,31951013,45903965:
      P.SetFacade(ARCH_STONE,$c9b49c,$e1d3bb,3.45);
    { Sadovaya-Sukharevskaya, Malaya and Bolshaya Sukharevskaya.
      The near-side shopfronts and the deeper stone bases on the slope
      read together from the Samotechnaya flyover. }
    19920879:P.SetFacade(ARCH_STONE,$d4cdc0,$f0ebe1,3.21,ARCH_SHOP);
    139069942:P.SetFacade(ARCH_STONE,$e1bf80,$f6e8cd,3.48,ARCH_ASHLAR);
    16380434:P.SetFacade(ARCH_STONE,$cdb48c,$e8d6b3,3.18,ARCH_ASHLAR);
    16374777:begin
      P.SetFacade(ARCH_RESIDENTIAL,$bda98f,$e3d6c6,3.25,ARCH_SHOP);
      P.PassageRise:=0.52
    end;
    16374844:begin
      P.SetFacade(ARCH_STONE,$c1977f,$dec6b6,3.38,ARCH_ASHLAR);
      P.TwoStoreyBase:=True; P.PassageRise:=0.78
    end;
    16374842:begin
      P.SetFacade(ARCH_STONE,$ccad87,$ead4b5,3.54,ARCH_ASHLAR);
      P.TwoStoreyBase:=True; P.PassageRise:=0.74
    end;
    16374883:P.SetFacade(ARCH_STONE,$e0d6bd,$f5ebd7,3.36,ARCH_ASHLAR);
    16374885:P.SetFacade(ARCH_CURTAIN,$7e969f,$d2c9b9,2.52,ARCH_SHOP);
    13101144:P.SetFacade(ARCH_STONE,$d6c9b8,$f2ecdf,3.25,ARCH_SHOP);
    16374695:P.SetFacade(ARCH_STONE,$d2b69e,$f0e2d3,3.15,ARCH_SHOP);
    16374692,16374694:P.SetFacade(ARCH_STONE,$e3e1da,$eeeae1,3.45);
    79685502:P.SetFacade(ARCH_CURTAIN,$718c98,$b8c6cb,2.23,ARCH_CURTAIN);
    47642647,16374882,45861096,36358823,129496252:
      P.SetFacade(ARCH_RESIDENTIAL,$cdb79c,$dcceb7,3.52);
  end;
  { Local front normals select only the street side. No balconies facing
    the courtyard of a neighbouring building or across a narrow alley. }
  case Id of
    42806671:P.SetRelief(srOrder,-0.4864,0.8738,$a49685,4);
    52749593:P.SetRelief(srBalconies,-0.6332,0.774,$9a8b7b,3,$6c);
    10492247,10617168:P.SetRelief(srBalconies,-0.79,0.61,$a38b73,4,$14);
    11341178:P.SetRelief(srBalconies,0.78,-0.63,$946959,3,$2c);
    11341179:P.SetRelief(srOrder,0.78,-0.63,$b99772,2);
    11339566:P.SetRelief(srBalconies,0.81,-0.58,$977965,3,$58);
    11339567:P.SetRelief(srBalconies,0.95,-0.31,$83796f,3,$68);
    41084349,261251444,41084306,41084307:P.SetRelief(srBalconies,-0.98,0.20,$af9373,3,$4c);
    481670044,53048053,53048052,53071749,481669986:
      P.SetRelief(srBalconies,-1.0,0.04,$8f7e71,4,$5c);
    53048050,53048051,38544287,38544288:
      P.SetRelief(srLoggias,1.0,-0.04,$9d8c74,3);
    29047098:P.SetRelief(srBalconies,0.9922,0.1243,$95836c,3,$6e);
    53071745:P.SetRelief(srOrder,0.9942,0.1071,$f4ebd0,2);
    17443834,17443835:P.SetRelief(srOrder,-0.9983,-0.0581,$b5a58b,2);
    1840334:P.SetRelief(srBalconies,-0.2005,-0.9797,$a79983,3,$dc);
    1840638:P.SetRelief(srBalconies,-0.9998,-0.0205,$b2a08a,3,$6e);
    8782298:P.SetRelief(srBalconies,-0.972,-0.234,$877462,3,$6c);
    40859068,28258915,62405344:P.SetRelief(srBalconies,-0.99,-0.14,$928174,3,$2c);
    32545680,3881262:P.SetRelief(srOrder,P.FrontX,P.FrontZ,$9a8875,2);
    43684287:P.SetRelief(srBalconies,0.78,0.63,$a79378,3,$2e);
    39811014,594736734,61597530,48289029,48289017:
      P.SetRelief(srBalconies,-0.74,-0.68,$a08c73,3,$6c);
    11326388:P.SetRelief(srAttic,-0.773,-0.634,$63727a,1);
    53830886,156291411,53830889:P.SetRelief(srBalconies,-0.23,-0.97,$9c8a77,3,$2c);
    53830808,53816205:P.SetRelief(srLoggias,-0.21,-0.97,$a99881,3);
    53830822,39578446:P.SetRelief(srLoggias,0.20,0.98,$b8aa96,3);
    39645528:P.SetRelief(srLoggias,0.97,-0.25,$bab09d,3);
    160318329:P.SetRelief(srBalconies,-0.999,0.034,$8c7869,3,$14);
    47625080:P.SetRelief(srBalconies,0.98,-0.22,$998167,3,$0c);
    17682457,17682467:P.SetRelief(srBalconies,-0.98,0.21,$8d7a62,3,$14);
    52106125:P.SetRelief(srOrder,0.934,0.358,$cbc4af,2);
    52106131:P.SetRelief(srBalconies,0.925,0.380,$a36a57,3,$68);
    632582022:P.SetRelief(srBalconies,0.917,0.398,$ba9559,3,$58);
    52106137,52917409:P.SetRelief(srBalconies,0.92,0.39,$8e735a,3,$2c);
    32113449,52909890:P.SetRelief(srBalconies,0.8,0.61,$c5b598,3,$3c);
    3596811,3596809,46965711,9941129:P.SetRelief(srBalconies,-0.81,-0.59,$baaa90,4,$2c);
    32113444,32113437:P.SetRelief(srBalconies,-0.78,-0.62,$ab8f70,3,$34);
    52582020,16682989:P.SetRelief(srBalconies,0.78,0.62,$ad9272,3,$14);
    16682984:P.SetRelief(srOrder,0.66,0.75,$b39b82,1);
    1421034,31951019,84752786,210508758,31951007,31951013,45903965:
      P.SetRelief(srBalconies,0.26,0.96,$a28d72,3,$6c);
    47642647,16374882,45861096,36358823,129496252:
      P.SetRelief(srLoggias,-0.29,0.96,$ae9a83,4);
    19920879:P.SetRelief(srOrder,-0.01,1.0,$b3a799,3);
    139069942:P.SetRelief(srOrder,0.02,-1.0,$cbac82,4);
    16380434:P.SetRelief(srOrder,0.05,-1.0,$b89670,3);
    16374777:P.SetRelief(srBalconies,0.12,-0.99,$92785d,3,$6c);
    16374844:P.SetRelief(srBalconies,0.22,-0.98,$956e57,4,$ac);
    16374842:P.SetRelief(srBalconies,0.24,-0.97,$b2916c,3,$5c);
    16374883:P.SetRelief(srOrder,-0.24,0.97,$b9a78a,3);
    13101144:P.SetRelief(srOrder,-0.23,0.97,$8e7c70,3);
    16374695:P.SetRelief(srOrder,0.23,-0.97,$bb9f89,2);
    47513235:begin P.BakeLayout:=True; P.Plinth:=$8b705c end;
    17682463,8611899,102747706,45463570,45463575,47513223,47625595,86412531:
      begin P.BakeLayout:=True; P.Plinth:=$a2917d end;
  end;
  { Downhill shop fronts. Keep the datum of upper streets running over
    the tunnel and of buildings with explicit foundations. }
  case Id of
    17443835,17443834,481670044,62405344,40437978,40859068,1120578,361992,
    31951019,31951007,31951013,52105025:P.MaxPlinth:=1.05;
    8782298,47186479,37447149:P.MaxPlinth:=1.60;
    53048053,40859073,131712713,670822961,41084353,1427107,1427122,1427127,
    52749593,42806672,37757057,16386205,129496252,129496253,36358868,
    36358869,210508758,84752786,45903964,32113493,52582020,16682989,52917409,
    45463075,45463592,6405114,45463594,1777729,6011325,6011326,6011327,
    16469027,45404891,45404892,16374693,19920879,139069942,16380434,
    16374777,16374844,16374842,16374883,16374885,13101144,16374695,
    16374692,16374694:P.MaxPlinth:=1.05;
    210470817,292180531,47218702,160318329,7078119,430056476,
    670829526,1840334,1840638,37769512:P.MaxPlinth:=1.00;
    42806671:P.MaxPlinth:=2.68;
    16682983:P.MaxPlinth:=1.94;
  end;
end;

procedure SatireBoard(const B:TPlacedMesh);
const Ink=$f7e9d7;Z=25.82;
  procedure Upper(X:Single;const Lines:array of Single);
  begin
    B.Stencil(X,10.87,Z,1.05,1.27,0.26,0,Ink,Lines);
  end;
  procedure Lower(X:Single;const Lines:array of Single);
  begin
    B.Stencil(X,7.23,Z,1.50,2.52,0.22,0.66,Ink,Lines);
  end;
begin
  Upper(14.98,[0,1,1,1,-1,0,0.5,1,0.5,0]);
  Upper(16.55,[1,1,0,1,0,0,1,0,-1,0,0,0.54,0.78,0.54]);
  Upper(18.07,[0,0,0.44,1,0.56,1,1,0,-1,0,0.22,0.34,0.78,0.34]);
  Upper(19.49,[0,1,1,1,-1,0,0.5,1,0.5,0]);
  Upper(21.02,[0,0,0,1,0.79,1,1,0.88,1,0.67,0.79,0.54,0,0.54]);
  Lower(14.97,[1,0.91,0.79,1,0.37,1,0.12,0.85,0,0.53,0.04,0.22,0.27,0.04,0.74,0,1,0.12]);
  Lower(17.02,[0,0,0.44,1,0.53,1,1,0,-1,0,0.18,0.35,0.79,0.35]);
  Lower(18.99,[0,1,1,1,-1,0,0.5,1,0.5,0]);
  Lower(21.09,[0,1,0,0,1,1,1,0]);
  Lower(23.23,[0,0,0,1,0.74,1,0.96,0.89,0.96,0.62,0.76,0.51,0,0.51]);
  Lower(25.21,[0,1,0,0,0.47,0,0.69,0.1,0.69,0.38,0.48,0.48,0,0.48,-1,0,1.13,0,1.13,1]);
end;

{ An open loggia is a gap through the upper volume. The original ground
  outline below the sill remains continuous for routing and collision. }
procedure CitydelFacade(var T:TStreetCrown);
  procedure Pier(L,R:Single);
  var W,C:Single;
  begin
    W:=R-L;C:=(L+R)*0.5;
    with T do begin
      B.Tier(C,0,10.43,35.28,W,10.98,W,10.98,$d3cabe,ARCH_RIBBON,Round(W/2.5),6);
      B.Box(L,10.4,5.45,L+0.69,35.37,5.82,$e5ddd1);
      B.Box(R-0.69,10.4,5.45,R,35.37,5.82,$e5ddd1);
      Volume(C,0,10.43,35.28,W,10.98);
    end;
  end;
begin
  Pier(-43.05,-14.5);
  Pier(-0.15,13.43);
  Pier(28.55,43.04);
  with T do begin
    B.Box(-43.06,9.95,-5.51,43.06,10.72,5.84,$e5e0d1);
    B.Tier(0,0,35.22,38.2,86.18,11.02,86.18,11.02,$dfd9c8,ARCH_CLADDING);
    B.Box(-43.1,35.19,-5.6,43.1,35.37,5.85,$827a70);
    B.Tier(0,0,38.17,42.34,86.14,10.98,86.14,10.98,$96aaba,ARCH_CURTAIN,44,1);
    B.Box(-43.23,42.24,-5.8,43.23,42.68,5.78,$dbd5c7);
    { Underside of the lintel is visible from the street on both sides. }
    B.Face(B.P(-43.03,35.21,5.5),B.P(43.03,35.21,5.5),
      B.P(43.03,35.21,-5.5),B.P(-43.03,35.21,-5.5),Vector3(0,-1,0),$a69e96);
    Volume(0,0,35.23,42.62,86.23,11.1);
  end;
end;


{ Sloping wings and round entrance of the shopping centre. Set an independent
  front normal for each run, so the arches stay square to the wall. }
procedure AtriumEntrance(var T:TStreetCrown);
const Up:TVector3=(X:0;Y:1;Z:0);
var I:Integer; A:Single;R,U:TVector3;
  procedure Shops(X0,Z0,X1,Z1:Single;Count:Integer;Paint:Cardinal);
  var F:TPlacedMesh;DX,DZ,W,L:Single;J:Integer;
  begin
    DX:=X1-X0;DZ:=Z1-Z0;W:=Sqrt(Sqr(DX)+Sqr(DZ));
    F.Init(T.B.Mesh,T.B.P(X0,0,Z0),T.B.Front*DX-T.B.Right*DZ);
    F.Panel(0,0.06,W,4.0,0.18,$625859,ARCH_CURTAIN,Count*3,1);
    F.Panel(0,4.0,W,13.07,0.18,Paint,ARCH_ARCADE,Count,1);
    F.Box(-0.2,12.81,-0.36,W+0.2,13.42,0.72,$e5cda9);
    F.Box(-0.31,13.39,-0.5,W+0.31,14.04,0.91,$869393);
    F.Box(-0.19,3.8,-0.39,W+0.19,4.17,0.47,$cfad82);
    for J:=0 to Count do begin
      L:=W*J/Count;
      F.Box(L-0.77,-0.16,-0.62,L+0.77,12.88,0.87,$d9ae80);
      F.Box(L-0.87,-1.89,-0.79,L+0.87,0.43,0.98,$827771);
      F.Box(L-0.93,9.37,-0.36,L+0.93,9.87,1.08,$edd8ad);
    end;
  end;
begin
  Shops(-104.4,2.6,-64.2,14.9,4,$c28366);
  Shops(-54.3,10.2,-29.1,13.0,3,$b66050);
  Shops(-29.1,13.0,-7.5,16.8,2,$b66050);
  Shops(16.7,26.2,59.8,51.8,5,$b65e50);
  with T do begin
    B.Tier(-63,-14.5,13.56,20.44,69.3,38.2,69.3,38.2,$e0b883,ARCH_STONE,9,1);
    B.Tier(-57,-18.7,20.4,23.44,46.6,24.1,46.6,24.1,$c99e74,ARCH_CLADDING);
    B.Box(-98.16,19.95,-34.2,-27.86,20.83,5.13,$f5dec2);
    B.Box(-80.76,23.03,-31.06,-33.16,23.74,-6.49,$dac6a8);
    Volume(-63,-14.5,13.51,20.61,69.3,38.2);
    Volume(-57,-18.7,20.6,23.5,46.6,24.1);
    { Entrance glazing wraps around the rounded part of the footprint.
      The raised lantern and outward ribs remain legible above the shops. }
    B.Drum(7.7,15.4,-1.89,0.37,16.81,16.81,24,$827771);
    B.Drum(7.7,15.4,0.31,15.75,16.4,16.4,24,$435464,ARCH_CURTAIN,2,4,False);
    B.Drum(7.7,15.4,15.64,16.6,17.1,16.87,24,$505764,0,1,1,False,True);
    B.Drum(7.7,15.4,16.57,18.43,16.87,12.12,24,$68727b,0,1,1,False);
    B.Drum(7.7,15.4,18.41,19.68,12.12,6.15,24,$697982);
    B.Drum(7.7,15.4,19.61,21.88,6.22,5.78,16,$4b6072,ARCH_CURTAIN,2,1,False);
    B.Drum(7.7,15.4,21.85,24.27,5.84,4.08,16,$576372,0,1,1,False);
    B.Drum(7.7,15.4,24.26,25.44,4.08,0.45,16,$657582);
    for I:=0 to 11 do begin
      A:=(I-5.5)*Pi/12;
      U:=B.Front*Cos(A)+B.Right*Sin(A);
      R:=B.P(7.7,0,15.4)+U*16.52;
      B.Member(R,R+Up*15.86,TVector3.CrossProduct(Up,U),0.38,0.42,$343e48);
      B.Member(R+Up*16.64,R+Up*19.72-U*10.4,TVector3.CrossProduct(Up,U),0.24,0.38,$414953);
    end;
    Volume(7.7,15.4,13.45,18.6,27.3,27.3);
    Volume(7.7,15.4,18.6,24.5,11.9,11.9);
  end;
end;


{ The building outline represents a tapered commercial base, not the
  footprint of the two residential towers. Keep it as the ground obstacle. }
procedure KurskTowers(var T:TStreetCrown);
const Up:TVector3=(X:0;Y:1;Z:0);
      White=$edece8;Blue=$47647b;
var Wall:TPlacedMesh; I:Integer;
  procedure Shaft(X,Z,Sign:Single);
  const Width=51.0;Depth=17.6;Bend=3.0;Bays=12;
  var W:TPlacedMesh;A:TVector3; K,S:Integer; U,H,L:Single;
  begin
    W.Init(T.B.Mesh,T.B.P(X,0,Z),T.B.Right*Sign);
    W.CurvedWing(0,0,20.57,24.45,47.3,14.4,2.65,Bays,$354855,ARCH_CURTAIN,2,1,7);
    W.CurvedWing(0,0,24.36,95.3,Width,Depth,Bend,Bays,Blue,ARCH_CURTAIN,2,20,7);
    for S:=-1 to 1 do if S<>0 then begin
      for K:=0 to Bays do begin
        U:=2.0*K/Bays-1;
        A:=W.BowPoint(0,S*(Depth*0.5+0.07),24.38,Width,Bend,U);
        W.Member(A,A+Up*70.80,W.Right,0.94,0.54,White);
      end;
      for K:=1 to 3 do begin
        A:=W.P(S*(Width*0.5+0.07),24.38,(K-2)*Depth/4);
        W.Member(A,A+Up*70.80,W.Front,0.81,0.54,White);
      end;
    end;
    for K:=0 to 4 do begin
      H:=24.32+K*17.78;
      if K in [0,4] then L:=1.46 else L:=0.85;
      W.CurvedWing(0,0,H-0.21,H+L-0.21,Width+0.62,Depth+0.64,Bend,Bays,White);
    end;
    T.Volume(X+Sign*1.5,Z,20.7,96.31,19.05,51.25);
  end;
  { Wide angled pylons in the street glazing. }
  procedure Pier(X,Waist,Head,Lean:Single);
  var A,C,D,E:TVector3;
  begin
    with Wall do begin
      A:=P(X-Waist*0.5,0.03,0.36); C:=P(X+Waist*0.5,0.03,0.36);
      D:=P(X+Lean+Head*0.5,20.85,0.36); E:=P(X+Lean-Head*0.5,20.85,0.36);
      Face(A,C,D,E,Front,White,ARCH_CLADDING);
      Face(A,E,E-Front*0.7,A-Front*0.7,TVector3.CrossProduct(Front,E-A).Normalize,$ced1d2);
      Face(C,D,D-Front*0.7,C-Front*0.7,TVector3.CrossProduct(D-C,Front).Normalize,$ced1d2);
    end;
  end;
begin
  Shaft(11.9,50.2,1);
  Shaft(-3.3,-32,-1);
  Wall.Init(T.B.Mesh,T.B.P(17.25,0,82.18),T.B.Front*0.999-T.B.Right*0.045);
  Pier(-7.4,3.8,6.6,-0.6);Pier(6.6,4.1,8.0,0.27);
  Wall.Init(T.B.Mesh,T.B.P(-14.18,0,10.15),T.B.Right*(-0.9716)+T.B.Front*0.2364);
  for I:=0 to 5 do Pier(-60+I*24,5.6,11.3,2.51);
end;


{ Long loggias on the end walls of Zemlyanoy Val 41 and alternating
  balcony bays above the low shop wing. Only their continuous projecting
  frames need geometry. Glazing and terracotta panels repeat in the shader. }
procedure ZemlyanoySlab(const B:TPlacedMesh);
var I,J:Integer; F:TPlacedMesh; H,U:Single;
  procedure Loggia(const M:TPlacedMesh;X,Width,Depth:Single;Bays:Integer);
  var L,R:Single;
  begin
    L:=X-Width*0.5; R:=X+Width*0.5;
    M.Box(L-0.14,4.52,-0.08,R+0.14,47.51,Depth-0.09,$ab7967);
    M.Panel(L,4.68,R,47.46,Depth,$b27e6a,ARCH_RIBBON,Bays,11);
    M.Box(L-0.19,4.58,-0.07,L,47.5,Depth+0.07,$d4cbc0);
    M.Box(R,4.58,-0.07,R+0.19,47.5,Depth+0.07,$d4cbc0);
  end;
begin
  for I:=-1 to 1 do if I<>0 then begin
    F.Init(B.Mesh,B.P(I*79.52,0,0),B.Right*I);
    Loggia(F,0,11.98,0.45,5);
  end;
  for I:=0 to 5 do begin
    U:=-53.93+22.35*I;
    F.Init(B.Mesh,B.P(U,0,6.42),B.Front);
    Loggia(F,0,4.46,0.81,2);
    for J:=1 to 10 do begin
      H:=4.68+J*(47.46-4.68)/11;
      F.Box(-2.39,H-0.1,0.72,2.39,H+0.07,0.98,$eee3d7);
    end;
  end;
end;

{ Sadko's tall narrow office block rises from a much wider entrance
  floor plan. Preserve the rounded entrance at pedestrian level. }
procedure SadkoTower(var T:TStreetCrown);
var I:Integer; H,U:Single;
begin
  with T do begin
    Paint:=$24384b; Trim:=$697881;
    Block(-3.9,-7.2,11.14,69.66,42.01,19.86,ARCH_RIBBON,17,14,0);
    for I:=0 to 7 do begin
      U:=-24.89+I*5.995;
      B.Box(U-0.074,11.25,2.59,U+0.074,69.58,2.94,$88929a);
      B.Box(U-0.074,2.52,2.64,U+0.074,11.28,3.05,$d7d4ca);
    end;
    for I:=1 to 14 do begin
      H:=11.14+(69.66-11.14)*I/14;
      B.Box(-24.98,H-0.09,2.60,17.14,H+0.08,2.89,$80888a);
    end;
    B.Box(-25.26,10.7,-17.29,17.41,11.44,3.28,$cccac0);
    B.Box(-6.85,6.55,2.68,10.93,7.22,3.16,$273541);
    Belt(-3.9,-7.2,70.00,42.65,20.45,0.52);
    B.Box(-10.49,69.87,-14.5,12.14,71.62,-2.14,$65717b);
    B.Drum(-13.0,7.68,3.84,4.32,7.15,7.15,20,$dcdad3);
    B.Drum(-13.0,7.68,4.23,5.43,6.89,6.89,20,$a7b2b9);
    B.Drum(-13.0,7.68,5.32,5.72,7.03,7.03,20,$dbd9d2);
  end;
end;

procedure GardenRingCrown(Id:Int64;var T:TStreetCrown);
const Up:TVector3=(X:0;Y:1;Z:0);
var Side,I:Integer; X,Angle:Single;Center,Radial,Cross:TVector3;
    Flank:TPlacedMesh;
begin
  with T do case Id of
    1395638875:CitydelFacade(T);
    27566774:AtriumEntrance(T);
    1205157833:KurskTowers(T);
    7076478:ZemlyanoySlab(B);
    670829526:SadkoTower(T);
    29047098:begin
      Flank.Init(B.Mesh,B.P(-33.25,0,-0.05),B.Front*0.0597-B.Right*0.9982);
      Flank.Panel(-12.49,-3.48,12.49,0.02,0.16,$938273,ARCH_ASHLAR,5,1);
      Flank.Box(-12.57,-0.27,-0.07,12.57,0.11,0.35,$b7a688);
    end;
    45463594:begin
      { Park Kultury. The south-east convex screen is framed by two
        rounded shafts and a stepped steel brow, visible from the river. }
      Block(0,-2.14,4.41,52.93,24.5,18.3,ARCH_CURTAIN,14,12);
      B.Box(-8.66,4.44,6.42,8.66,52.77,9.86,$586977);
      B.Bow(0,9.81,4.46,52.82,16.3,2.72,0.09,8,$91aab8,ARCH_CURTAIN,1,12);
      Volume(0,8.95,4.5,52.9,17.4,5.63);
      for I:=1 to 3 do begin
        Center:=B.BowPoint(0,9.98,4.52,16.3,2.72,0.5*I-1);
        B.Member(Center,Center+Up*48.46,B.Right,0.35,0.48,$727e86);
        B.Member(Center+Up*48.31,Center+Up*52.5+B.Front*2.03,B.Right,
          0.29,0.42,$66737c);
      end;
      for I:=0 to 4 do
        if I<>1 then
          B.Bow(0,9.78,39.46+I*3.23,40.13+I*3.23,16.45,2.77,0.51,8,$6b7276);
      B.Bow(0,9.76,25.13,25.89,16.46,2.77,0.43,8,$69747a);
      B.Bow(0,9.72,4.42,5.23,16.48,2.78,0.46,8,$52616e);
      B.Bow(0,10.03,56.77,57.24,17.89,2.94,1.4,10,$445460);
      B.Bow(0,10.02,55.41,55.65,17.66,2.94,0.87,10,$53636f);
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*9.36;
        B.Box(X-1.42,4.42,6.75,X+1.42,54.86,9.3,$b3b4b1);
        B.Drum(X,9.36,5.18,54.64,1.48,1.48,12,$869ca7,ARCH_CURTAIN,1,12);
        B.Drum(X,9.36,54.59,55.14,1.56,1.56,12,$87959e);
        B.Box(Side*11.54-0.76,4.46,3.31,Side*11.54+0.76,51.25,7.53,$bcbeba);
        Flank.Init(B.Mesh,B.P(12.13*Side,0,-2.67),B.Right*Side);
        Flank.Bow(0,0,9.18,50.43,13.4,2.43,0.15,7,$899eaa,ARCH_CURTAIN,1,10);
        Flank.Bow(0,0,50.44,50.87,14.18,2.64,1.23,7,$4b5c65);
        Flank.Bow(0,0,24.65,25.23,13.7,2.48,0.36,7,$727d80);
        B.Box(X-1.14,4.01,-11.88,X+1.14,53.49,-4.24,$adada9,ARCH_CLADDING);
      end;
      B.Box(-6.8,52.89,-7.41,6.8,55.11,4.46,$9ca9ad,ARCH_CLADDING);
    end;

    1777729:begin
      { Ostozhenka. Central risalit and the square attic above the
        pale main order. The rest of the block keeps its courtyards. }
      B.Panel(-5.71,4.18,5.51,13.75,26.99,$c4d5dd,ARCH_ARCADE,3,2);
      B.Panel(-5.66,0.21,5.45,4.12,26.98,$9ba8a7,ARCH_ASHLAR,3,1);
      B.Box(-6.22,4.04,24.37,6.12,4.5,27.47,$e1dfd5);
      B.Box(-6.14,13.44,24.65,6.01,14.02,27.6,$f3eee2);
      B.Box(-6.41,16.37,24.51,6.19,16.94,27.68,$eeeae2);
      B.Box(-5.91,16.71,16.39,5.69,18.62,27.17,$d5ddda);
      B.Box(-6.16,18.51,16.1,5.95,18.96,27.6,$e6e5db);
      B.Tier(-0.1,21.95,18.87,21.43,11.86,11.41,8.58,8.29,$747979);
      Volume(-0.1,21.95,16.74,20.52,11.65,11.41);
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*5.03-0.1;
        B.Box(X-0.44,4.24,26.75,X+0.44,13.67,27.48,$e9e9df);
        B.Box(X-0.68,12.77,26.62,X+0.68,13.62,27.66,$f3eee3);
        B.Drum(X,27.16,4.18,12.89,0.45,0.38,8,$f4efe4);
      end;
    end;
    16374693:begin
      { Sheremetev hospital. The curved wings are the original OSM
        outline. The central order projects past the curved entrance. }
      Colonnade(B,0,-8.7,0.27,11.86,17.35,1.39,14,$f2efe9);
      B.Drum(0,-8.7,11.79,12.58,18.55,18.55,32,$eeeae1);
      B.Drum(0,-8.7,12.58,15.31,18.57,6.85,32,$839d90);
      Cupola(B,0,-16,13.4,10.87,10.42,$e7e8e4,$b2bfcb,$d7ad55);
      Volume(0,-16,11.9,22.64,17,17);
      PedimentFront(B,0,9.43,12.09,27,3.42,$cdd3d0,$f1efe6);
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*70.95;
        Portico(B,X,47.02,0.24,11.93,24.38,4.78,2.8,6,$c6d3db,$edece4,$92aca1);
        B.Tier(X,28.49,11.86,15.52,32.14,32.34,4.81,10.3,$849f92);
        Volume(X,28.49,11.9,14.4,24,28);
      end;
    end;
    16682983:begin
      { The theatre has an almost blank wall and a low circus dome.
        The deep box-office canopy is visible before descending below it. }
      B.Drum(-1,-1.2,16.09,17.6,17.6,17.32,28,$817e78);
      B.Drum(-1,-1.2,17.59,20.07,17.4,12.41,28,$959ea3);
      B.Drum(-1,-1.2,20.06,21.03,12.41,4.6,28,$a4a9aa);
      B.Drum(-1,-1.2,21,21.68,4.63,4.59,16,$81888a);
      Volume(-1,-1.2,16.2,20.1,26,26);
      B.Panel(-33,0.14,2.1,4.43,25.39,$646875,ARCH_CURTAIN,20,1);
      B.Box(-33,4.38,25.01,2.42,5.08,28.38,$973b34);
      B.Box(-33,4.95,25.19,2.43,5.34,28.44,$e7dfd1);
      B.Box(13.45,5.67,24.2,28.85,13.93,25.71,$e6ded2);
      B.Panel(13.88,6.09,28.41,13.52,25.73,$842c34);
      SatireBoard(B);
      for I:=0 to 3 do begin
        X:=-29.6+I*6.53;
        B.Box(X-1.11,10.77,25.06,X+1.11,13.35,25.66,$666565);
        B.Triangle(B.P(X-1.08,10.82,25.67),B.P(X+1.08,10.82,25.67),
          B.P(X,9.82,25.67),B.Front,$666565);
        B.Panel(X-0.8,11.92,X-0.16,12.26,25.68,$2d3034);
        B.Panel(X+0.16,11.92,X+0.8,12.26,25.68,$2d3034);
      end;
    end;
    35983848:begin
      { Krasnye Holmy. The hotel is a cylinder with a stepped service
        wing and a restaurant which flares out above the drum. }
      B.Drum(0,0,6.93,121.8,12.35,12.35,32,$a9b5b7,ARCH_RIBBON,1,30);
      Volume(0,0,6.93,122,21.8,21.8);
      for I:=0 to 15 do begin
        Angle:=(I+0.25)*Pi/8;
        Radial:=B.Right*Sin(Angle)+B.Front*Cos(Angle);
        Center:=B.Origin+Radial*12.3;
        B.Member(Center+Up*7.0,Center+Up*123.7,Radial,0.68,0.64,$d4d0c3);
      end;
      Paint:=$c1bcaf;
      Block(0,13.3,6.88,79.7,14.4,10.6,ARCH_STONE,4,19);
      Block(0,21.7,6.89,57.5,12.6,6.5,ARCH_STONE,3,13);
      Block(0,28.0,6.91,36.4,11.3,6.5,ARCH_STONE,3,8);
      Belt(0,13.3,80.14,14.83,11,0.8);
      Belt(0,21.7,58.0,12.9,6.9,0.82);
      Belt(0,28.0,36.95,11.7,6.9,0.9);
      B.Drum(0,0,121.6,123.45,12.72,12.3,32,$cacbc3);
      B.Drum(0,0,123.4,130.3,8.35,8.35,24,$c2b9a2,ARCH_CLADDING,1,4,False);
      B.Drum(0,0,130.26,134.3,8.38,13.73,32,$777671,0,1,1,False);
      B.Drum(0,0,134.24,138.6,13.75,14.1,32,$57636a,ARCH_CURTAIN,2,1,False);
      B.Drum(0,0,138.54,139.26,14.46,14.35,32,$d9d3ba,0,1,1,True,True);
      B.Drum(0,0,139.24,141.65,13.35,9.1,32,$989c98);
      for I:=0 to 7 do begin
        Angle:=I*Pi/4;
        Radial:=B.Right*Sin(Angle)+B.Front*Cos(Angle);
        Center:=B.Origin+Radial*12.41;
        B.Member(Center+Up*119.5,Center+Up*141.67,Radial,0.63,0.57,$c9cac4);
        B.Member(Center+Up*126.1,Center-Radial*4.2+Up*130.6,
          Radial,0.37,0.38,$838989);
      end;
      B.Member(B.P(-6.3,141.4,2.6),B.P(-6.3,159.9,2.6),B.Right,0.34,0.36,$868782);
      B.Member(B.P(3.2,141.4,-5.7),B.P(3.2,146.8,-5.7),B.Right,0.42,0.40,$82817d);
    end;
    35983847:begin
      { Music house. The OSM way is the low platform. Keep its outline
        and stand the annular glazed hall over the inner circular base. }
      Center:=B.P(3.05,0,-4.35);
      B.Origin:=Center;
      B.Drum(0,0,10.8,32.8,32.2,32.2,32,$87969a,ARCH_CURTAIN,3,6);
      Volume(0,0,5,39.2,57,57);
      for I:=0 to 15 do begin
        Angle:=I*Pi/8;
        Radial:=B.Right*Sin(Angle)+B.Front*Cos(Angle);
        Center:=B.Origin+Radial*33.02;
        B.Member(Center+Up*5,Center+Up*32.72,Radial,1.56,1.25,$b6a384);
        B.Member(Center+Up*22.2,Center+Radial*4.42+Up*31.48,
          Radial,0.86,0.94,$887866);
        B.Member(Center+Up*22.2,Center-Radial*0.52+Up*31.78,
          Radial,0.82,1.1,$857461);
      end;
      B.Drum(0,0,31.12,32.1,38.04,38.08,48,$706b5f,0,1,1,False,True);
      B.Drum(0,0,32.09,36.85,38.08,32.06,48,$a3a197,ARCH_CLADDING,1,3,False);
      B.Drum(0,0,36.84,38.59,32.06,32.06,48,$545f62,ARCH_RIBBON,2,1,False);
      B.Drum(0,0,38.56,42.48,33.27,25.9,48,$8a9495,ARCH_CLADDING,1,2,False,True);
      B.Drum(0,0,42.46,45.55,25.9,15.2,48,$9ca5a6,ARCH_CLADDING,1,3,False);
      B.Drum(0,0,45.53,46.6,15.2,3.8,48,$b3b4af);
      B.Drum(0,0,46.56,47.26,3.6,2.08,16,$726959);
      B.Member(B.P(0,47.2,0),B.P(0,56.72,0),B.Front,0.44,0.47,$ac8847);
      { Gilt roof emblem, readable over the bridge parapet. }
      for I:=0 to 17 do begin
        Angle:=I*Pi/9;
        B.Member(B.P(2.85*Sin(Angle),53.19+2.85*Cos(Angle),0),
          B.P(2.85*Sin(Angle+Pi/9),53.19+2.85*Cos(Angle+Pi/9),0),
          B.Front,0.34,0.51,$c79c45)
      end;
      B.Member(B.P(-1.3,54.1,0),B.P(1.33,51.58,0),B.Front,0.5,0.55,$be9146);
    end;
    20151769:begin
      { Octagonal brick end of the adjacent riverside block. }
      B.Drum(0,0,33.7,38.6,12.43,12.43,8,$c48971,ARCH_STONE,3,1);
      B.Drum(0,0,38.58,39.27,12.85,12.85,8,$9f654c,0,1,1,True,True);
      B.Drum(0,0,39.23,43.04,12.85,6.08,8,$926355);
      B.Drum(0,0,43.01,47.4,5.94,5.94,8,$987165,ARCH_ARCADE,1,1);
      B.Drum(0,0,47.34,53.35,6.49,1.1,8,$91513a);
      Volume(0,0,33.7,43.04,22.2,22.2);
    end;

    950755102:begin
      { Paveletskaya Square. A clock set into the notched stone drum,
        viewed on the diagonal from the forecourt. The recesses run over
        several floors. The crown must read at the length of the square. }
      B.Drum(0,0,62.76,78.05,24.57,24.57,8,Paint,ARCH_STONE,5,4);
      B.Drum(0,0,77.88,79.18,25.08,24.98,8,Trim,0,1,1,True,True);
      B.Drum(0,0,79.13,97.3,21.95,21.95,8,$503b32,ARCH_CURTAIN,6,5);
      B.Drum(0,0,96.92,98.44,23.28,23.35,8,Trim,0,1,1,True,True);
      B.Drum(0,0,98.42,103.98,22.72,22.72,8,Paint,ARCH_ARCADE,5,1);
      B.Drum(0,0,103.91,104.88,23.12,23.24,8,Trim,0,1,1,True,True);
      B.Drum(0,0,104.86,105.55,20.87,20.45,8,$a78d72);
      Volume(0,0,62.8,79.18,44.1,44.2);
      Volume(0,0,79.1,104.9,39.4,39.4);
      for I:=0 to 7 do begin
        Angle:=I*Pi/4;
        Radial:=B.Right*Sin(Angle)+B.Front*Cos(Angle);
        Cross:=B.Right*Cos(Angle)-B.Front*Sin(Angle);
        for Side:=-2 to 2 do begin
          Center:=B.Origin+Radial*20.55+Cross*(Side*3.48);
          B.Member(Center+Up*79.0,Center+Up*97.42,Radial,1.52,1.0,Trim)
        end;
        Radial:=B.Right*Sin(Angle+Pi/8)+B.Front*Cos(Angle+Pi/8);
        Center:=B.Origin+Radial*21.59;
        B.Member(Center+Up*78.97,Center+Up*103.92,Radial,1.44,1.91,$e3c697);
        B.Member(Center+Up*104.87,Center+Up*107.24,Radial,1.94,1.94,$eccd98);
        B.Tier(21.59*Sin(Angle+Pi/8),21.59*Cos(Angle+Pi/8),
          107.19,110,1.88,1.88,0.12,0.12,$dbc391)
      end;
      Clock(-15.27,88.62,15.27,5.72,-Pi/4,$584737,$e9c381,$fae7ad);
    end;
    9903335:begin
      { Lower travertine wing. The centre ends in a large arched light. }
      B.Tier(0,0,42.85,48.68,90.68,20.41,86.9,12.58,$928975);
      B.Box(-14.18,38.52,7.86,14.18,47.82,10.44,Trim);
      B.Panel(-13.95,38.64,13.95,47.66,10.46,$dabd93,ARCH_ARCADE,5,1);
      B.Box(-7.12,30,10.39,7.12,46.6,11.38,$e1be94);
      B.Panel(-6.19,31.72,6.19,45.64,11.42,$d1ae81,ARCH_ARCADE,1,1);
      for I:=0 to 11 do begin
        Angle:=I*Pi/12;
        B.Member(B.P(7.03*Cos(Angle),46.5+6.6*Sin(Angle),10.85),
          B.P(7.03*Cos(Angle+Pi/12),46.5+6.6*Sin(Angle+Pi/12),10.85),
          B.Front,1.5,1.4,$dac19e);
        B.Triangle(B.P(0,46.46,10.96),
          B.P(7*Cos(Angle),46.5+6.57*Sin(Angle),10.96),
          B.P(7*Cos(Angle+Pi/12),46.5+6.57*Sin(Angle+Pi/12),10.96),
          B.Front,$d0b38b)
      end;
      Volume(0,0,42.92,48.68,88.7,17.4)
    end;

    32545680:begin
      { Red Gates. The projecting centre is on the long street wing. }
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*36.7;
        Block(X,42,30.85,43.8,19.5,26,ARCH_VERTICAL,5,3,0.64);
        Belt(X,42,44.5,20.8,27.3,1.35);
        Block(X,42,44.45,49.5,17.2,23.5,ARCH_ARCADE,5,1);
        Finials(X,42,49.5,16.3,22.4,3.8,4);
      end;
      Block(0,34,30.92,62.2,42.5,38,ARCH_VERTICAL,11,8,0.86);
      Belt(0,34,62.8,44,39.6,1.3);
      Block(0,34,62.8,71.5,37,34,ARCH_ARCADE,7,1);
      B.Box(-5.3,62.5,50.9,5.3,71.6,51.7,Trim);
      Medallion(0,67,51.8,3.94,$b1a184,False);
      Belt(0,34,72.1,38.5,35.6,0.95);
      Finials(0,34,72.1,35.4,31.8,6.6);
      Block(0,34,72,91,26,25,ARCH_VERTICAL,7,5,0.68);
      Belt(0,34,91.8,27.2,26.2,1.1);
      Finials(0,34,91.8,24.3,23.4,6.8,4);
      Block(0,34,91.8,102,17,17,ARCH_ARCADE,5,2);
      Finials(0,34,102,15,15,7.3);
      Spire(0,34,102,135,13,True);
    end;
    210470817:begin
      { Smolensky Passage. Three storeys on the pavement, green roof,
        glazed central arch and a narrow, recessed barrel-capped tower.
        The old street face is slightly skew to the office block. }
      Flank.Init(B.Mesh,B.P(0,0,49.70),B.Front*0.9914-B.Right*0.1304);
      Flank.Tier(0,-8.7,13.07,16.92,72.70,18.05,64.4,9.12,$698d82);
      Flank.Box(-36.27,12.69,-0.8,36.57,13.34,0.73,$ebdfcb);
      Flank.Box(-2.87,0.17,-2.0,2.87,14.31,0.87,$506171);
      Flank.Panel(-2.42,0.41,2.42,14.32,0.90,$688999,ARCH_CURTAIN,4,6);
      Flank.BarrelVault(0,14.3,-13.7,0.94,5.75,2.86,0.54,12,$4f6472,$f2e7d6);
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*2.83;
        Flank.Box(X-0.4,0,-0.15,X+0.4,14.45,1.26,$eadcca);
      end;
      Block(-2,-6.5,13.08,32.36,62.6,74.9,ARCH_CURTAIN,10,5,0.47);
      B.Tier(-4.4,-5.7,32.29,45.55,56.21,69.48,56.21,69.48,$a0acac,ARCH_FINS,10,3);
      B.Tier(-8,-9.6,45.48,65.35,39.8,56.0,39.8,56.0,$c4ae97,ARCH_VERTICAL,9,5);
      Belt(-8,-9.6,65.85,40.5,56.6,0.63);
      B.Tier(-8,26.8,13.08,65.75,37.7,24.3,37.7,24.3,$c6ad9a,ARCH_STONE,11,13);
      B.Panel(-11.82,13.19,-4.18,65.87,38.99,$466073,ARCH_CURTAIN,4,17);
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=-8+Side*4.07;
        B.Box(X-0.26,13.11,38.78,X+0.26,65.85,39.37,Trim);
      end;
      B.Box(-14.39,65.67,-36.74,-1.61,67.07,39.2,$b7b3a5);
      B.BarrelVault(-8,67,-36.66,39.16,12.46,6.51,0.83,16,$405667,$d5c9b8);
      Volume(-2,-6.5,13,45.55,62.6,74.9);
      Volume(-8,0.7,45.55,66.1,39.8,76.4);
      Volume(-8,1,66.1,72.8,12.2,75.6);
    end;
    292180531:begin
      { The annex steps away from the first cornice with terraces
        in pale stone on both sides of a dark central glass spine. }
      B.Tier(0,-10,13.39,23.3,56.52,88,56.52,88,$d8d1c4,ARCH_VERTICAL,17,3);
      B.Tier(0,-15,23.23,35.6,55.81,75,55.81,75,$c4bcb0,ARCH_VERTICAL,16,3);
      B.Tier(-1.5,-25,35.53,49.1,51.58,54,51.58,54,$d3cab8,ARCH_FINS,13,3);
      B.Tier(-2,1.0,13.39,23.41,26,83.5,26,83.5,$628696,ARCH_CURTAIN,8,3);
      B.Tier(-2,-5.41,23.34,36.1,24.31,72.5,24.31,72.5,$628696,ARCH_CURTAIN,8,3);
      B.Tier(-2,-18.54,36.03,49.6,24,64,24,64,$577b88,ARCH_CURTAIN,8,3);
      B.Tier(-2,-22.3,49.53,55.23,22,48.8,22,48.8,$6b9299,ARCH_CURTAIN,8,2);
      Volume(0,-10,13.39,23.3,56.52,88);
      Volume(0,-15,23.3,35.6,55.81,75);
      Volume(-1.5,-25,35.6,49.1,51.58,54);
      Volume(-2,-22.3,49.1,55.23,22,48.8);
    end;
    3881262:begin
      { Smolenskaya Square. Low horseshoe, flanking towers and a
        substantially taller recessed shaft with a stone shield. }
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*47;
        Block(X,14,30.96,64.7,25,39,ARCH_VERTICAL,6,9,0.93);
        Belt(X,14,65.6,27.1,41,1.5);
        Block(X,14,65.52,75.6,21,34,ARCH_ARCADE,5,2);
        Belt(X,14,76,22.1,35.5,0.8);
        Finials(X,14,76,20.4,33,5,5);
        Block(Side*29,9,30.95,57,12.6,32,ARCH_STONE,3,7);
      end;
      Block(0,14.4,30.88,98.5,49.4,48,ARCH_VERTICAL,13,17,1.06);
      Belt(0,14.4,99.6,50.7,49.2,1.58);
      Finials(0,14.4,99.6,47.6,45,9.3);
      Block(0,14.4,99.55,117.2,36.7,36.7,ARCH_VERTICAL,9,4,0.76);
      B.Box(-7.3,99.5,32.6,7.3,116.6,33.45,Trim);
      Medallion(0,108.1,33.61,6.65,$93866a,False);
      Medallion(0,108.1,34.55,4.7,$ccbc93,False);
      Belt(0,14.4,118.3,38.1,38.1,1.72);
      Finials(0,14.4,118.3,35.8,35.8,12.2,4);
      Block(0,14.4,118.25,131,23,23,ARCH_ARCADE,5,2,0.75);
      Finials(0,14.4,131,20.5,20.5,9.3);
      Spire(0,14.4,131,172,18.3,False);
    end;
    3556055:begin
      { Kudrinskaya Square, twin side towers turned toward the boulevard. }
      for Side:=-1 to 1 do if Side<>0 then begin
        X:=Side*40.8;
        Block(X,0,38.94,58,26,81,ARCH_STONE,7,5);
        Block(X,21,57.96,69,22,32,ARCH_VERTICAL,5,3,0.9);
        Belt(X,21,70,23,34,1.48);
        Finials(X,21,70,20.6,31.4,6.2,4);
      end;
      Block(0,1,38.94,83,41,29,ARCH_VERTICAL,11,11,0.72);
      Belt(0,1,84,42.3,30.5,1.62);
      Block(0,1,84,99,32,25,ARCH_STONE,9,4);
      Belt(0,1,100,33.8,26.5,1.44);
      Finials(0,1,100,30.4,23.4,12.4);
      Block(0,1,99.9,112,19.2,18.2,ARCH_ARCADE,5,2);
      Finials(0,1,112,17.7,16,6.2);
      Spire(0,1,112,152,16.2,True);
    end;
    2139294:begin
      { Oruzheyny. Deep blue horizontal glass courses, white vertical fins,
        three wings around the central stepped shaft. }
      Block(-42,-17,21.98,59.7,30,41,ARCH_FINS,8,10,0.62);
      Block(42,1,21.98,61.8,32,65,ARCH_FINS,8,11,0.76);
      Block(5,27,21.98,57.5,36,19,ARCH_FINS,9,10,0.72);
      Finials(-42,-17,59.7,29,40,4.6,7);
      Finials(42,1,61.8,31,64,4.6,8);
      Finials(5,27,57.5,35,18,4,9);
      Block(-3,-8,21.97,81.4,52,48,ARCH_RIBBON,18,16);
      Block(-3,-8,81.4,102,43.3,40,ARCH_RIBBON,16,6);
      Block(-3,-8,102,119.7,34.6,33,ARCH_FINS,9,5,0.82);
      Block(-3,-8,119.7,130.3,23.1,24.8,ARCH_FINS,6,3,1.1);
      for Side:=-1 to 1 do if Side<>0 then
        for I:=-3 to 3 do begin
          X:=-3+I*3.86;
          B.Box(X-0.46,57.4,-8+Side*24-0.45,X+0.46,81.6,-8+Side*24+0.46,Trim);
          B.Box(X-0.46,81.4,-8+Side*20-0.46,X+0.46,102,-8+Side*20+0.45,Trim);
        end;
      Finials(-3,-8,119.7,33.6,32,6.6,8);
      B.Tier(-3,-8,130.3,137.4,11.8,13,7.4,8.5,Trim);
      B.Tier(-3,-8,137.4,144,4,4,2.4,2.4,$a2a3a2);
    end;
    37447149:begin
      { Lower shopping gallery with two separate glass volumes. }
      Block(-67,28,19.12,84,49.9,43.2,ARCH_RIBBON,21,18);
      Belt(-67,28,84.8,50.6,44,1.2);
      Block(34,24,19.12,53.8,145,47,ARCH_CURTAIN,63,10);
      Belt(34,24,54.24,146.2,48.2,0.75);
      B.Box(-41,19.1,43,-38,83.8,47,Trim);
    end;
    5491495:begin
      { The small service shaft stands over the nose between the two
        portals. A narrower shoe clears both carriageways. }
      B.Box(-0.74,-7.2,-1.7,0.74,-0.44,1.57,$afa290);
      B.Tier(0,0,-0.66,-0.03,1.5,3.1,2.72,3.28,$b6a794);
      B.Box(-1.38,-0.17,-1.65,1.38,0.19,1.68,$cdbfaa);
      B.Box(-1.41,3.78,-1.70,1.41,4.14,1.70,$817868);
      B.Box(-1.38,2.46,-1.62,1.38,3.53,1.62,$564f46);
      for I:=0 to 4 do
        B.Box(-1.42,2.51+I*0.215,-1.68,1.42,2.58+I*0.215,1.68,$978e7e);
      B.Box(-0.78,-6.8,-1.78,0.78,-5.24,1.69,$655f56);
    end;
    2142863:begin
      { The clock faces both adjoining streets. }
      Block(34,30,27.89,36,23,26,ARCH_ARCADE,6,2,0.64);
      Belt(34,30,36.9,24.5,27.4,1.1);
      Finials(34,30,36.9,22.2,25,4.2,5);
      Block(34,30,36.82,47.4,16.2,16.2,ARCH_VERTICAL,5,2,0.64);
      B.Box(30,37.3,38,38,46.8,38.6,Trim);
      Clock(34,42,38.68,3.54,0,$516f83,$bda16b,$fff2ca);
      B.Box(41.8,37.3,26,42.6,46.8,34,Trim);
      Clock(42.68,42,30,3.54,Pi/2,$516f83,$bda16b,$fff2ca);
      Belt(34,30,48,17.5,17.5,0.95);
      Finials(34,30,48,15.4,15.4,4.5);
      Block(34,30,48,52.3,9,9,ARCH_ARCADE,3,1);
      Spire(34,30,52.3,64,6,False);
    end;
  end;
end;

{ The opposing road is visible between the piers of the Tagansky
  tunnel. Both directions must declare the same pairing. }
{ Upper carriageways along each outside wall. The other carriageway,
  an unrelated crossing and the bore itself must never support this strip. }
function GardenRingUpperWays(Id:Int64):TUpperWays;
begin
  case Id of
    14265749:Result:=TUpperWays.Create(196889685,133348986);
    24975074:Result:=TUpperWays.Create(131663248,297746829);
    23178246:Result:=TUpperWays.Create(156291387,685825894,685825895);
    23178248:Result:=TUpperWays.Create(522423710,105580429);
    156291407:Result:=TUpperWays.Create(1353401161,46507378);
    156291403:Result:=TUpperWays.Create(1021619636,55507776);
    156291373:Result:=TUpperWays.Create(26503192,154530898);
    23370194:Result:=TUpperWays.Create(26503192,452039152,24673671,154530900);
    23387882:Result:=TUpperWays.Create(180066461,1316798653,9017369,154527152);
    23387894:Result:=TUpperWays.Create(37449382,229558452);
    else Result:=nil
  end;
end;

function GardenRingCompanion(Id:Int64):Int64;
begin
  case Id of
    14265749:Result:=24975074;
    24975074:Result:=14265749;
    else Result:=0
  end;
end;

procedure GardenRingTunnel(Id:Int64;var Portal,Wall,Lamp:Cardinal;var Spacing:Single);
begin
  case Id of
    14265749,24975074:begin
      Portal:=$b4a07b;Wall:=$dfc594;Lamp:=$ffe5a2;Spacing:=7.4
    end;
    23178246,23178248:begin
      Portal:=$c5c6c2;Wall:=$dad1b9;Lamp:=$ffedc3;Spacing:=8.4
    end;
    156291403,156291407:begin
      Portal:=$e0cfb7;Wall:=$d9cdb5;Lamp:=$fff3d4;Spacing:=6.85
    end;
    156291373,23370194:begin
      Portal:=$d1d1cb;Wall:=$c6c7c1;Lamp:=$ffefcd;Spacing:=6.5
    end;
    23387882,23387894:begin
      Portal:=$c8b49e;Wall:=$d8c3a9;Lamp:=$ffe8ae;Spacing:=8.0
    end;
  end;
end;
