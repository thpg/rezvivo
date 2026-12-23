void PLUG_material_metallic_roughness(inout float metallic, inout float perceptualRoughness)
{
    metallic=0.0;
    float rough=abs(vBldDetailColor.a-1.375)<.01 ? .64 : abs(vBldDetailColor.a-1.125)<.01 ? .69 : abs(vBldDetailColor.a-1.25)<.01 ? .91 : (vBldDetailColor.a>=1.99) ? .49 :
        (abs(vBldDetailColor.a-1.5)<.01 ? .86 : abs(vBldDetailColor.a));
    perceptualRoughness=mix(rough,.94,
        vBldDetailColor.a>=0. ? rz_scene.w*smoothstep(.3,.84,normalize(vBldDetailNormal).y) : 0.);
}
