.section __DATA,__interpose,interposing
.p2align 3
.globl _shoji_land_interpose
_shoji_land_interpose:
	.quad _shoji_bootstrap_look_up_land
	.quad _bootstrap_look_up
	.quad _shoji_bootstrap_look_up2_land
	.quad _bootstrap_look_up2
