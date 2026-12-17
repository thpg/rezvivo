{ Screen emission is available only in the opaque colour pass.
  Reserve the top non-opaque codes for roughness on paved surfaces.
  Unmodified opaque samples (255), sky and emission are not reflective. }
'float rzPackRoad(float response) {' + #10 +
'    return (252.-floor(clamp(response,0.,1.)*13.+.5))/255.;' + #10 +
'}' + #10 +
'float rzReadRoad(float code) {' + #10 +
'    float q=252.-floor(255.*code+.5);' + #10 +
'    return q>=0. && q<=13. ? q*(1./13.) : -1.;' + #10 +
'}' + #10
