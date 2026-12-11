  # ######################################################################################################################## #
 # ##################################################### VM OPERATIONS #################################################### #
# ######################################################################################################################## #

type
  VMConvType* = enum
    vctSignedInt
    vctUnsignedInt
    vctFloat
    vctBool

  # All operations the virtual machine can execute.
  # Integer and float variants are kept separate so the back-end can select the
  # right hardware instruction without extra type information at runtime.
  VMOpCode* = enum
    vocHalt    = 0   ## Stop execution.

    # Arithmetic — integer
    vocAddi    = 1   ## dst += src  (int)
    vocSubi    = 2   ## dst -= src  (int)
    vocMuli    = 3   ## dst *= src  (int)
    vocDivi    = 4   ## dst /= src  (int)
    vocMod     = 5   ## dst %= src

    # Arithmetic — float
    vocAddf    = 6   ## dst += src  (float)
    vocSubf    = 7   ## dst -= src  (float)
    vocMulf    = 8   ## dst *= src  (float)
    vocDivf    = 9   ## dst /= src  (float)

    # Boolean / bitwise
    vocAnd     = 11  ## dst &= src
    vocOr      = 12  ## dst |= src
    vocNot     = 13  ## dst = ~src
    vocXor     = 14  ## dst ^= src

    # Stack / data movement
    vocPush    = 15  ## push src onto the call stack
    vocPop     = 16  ## pop top into dst
    vocMov     = 17  ## dst = src
    vocLoad    = 18  ## dst = mem[src]  (indirect load)
    vocStore   = 19  ## mem[dst] = src  (indirect store)

    # Control flow
    vocCall    = 20  ## call: dst=callee frame offset, src=caller return dst, size=return bytes; target and packed (frame bytes, arg bytes) follow
    vocRet     = 21  ## return R0 from current frame to the callsite
    vocJmp     = 22  ## unconditional jump; target in the next bytecode word
    vocJmpFalse = 23 ## jump if dst == 0; target in the next bytecode word

    # Negation — integer / float
    vocNegi    = 24  ## dst = -src  (int)
    vocNegf    = 25  ## dst = -src  (float)

    # Comparison — integer (result: 1 = true, 0 = false)
    vocEqi     = 26  ## dst = (src == dst)  (int)
    vocNeqi    = 27  ## dst = (src != dst)  (int)
    vocLti     = 28  ## dst = (dst  < src)  (int)
    vocLei     = 29  ## dst = (dst <= src)  (int)

    # Comparison — float
    vocEqf     = 30  ## dst = (src == dst)  (float)
    vocNeqf    = 31  ## dst = (src != dst)  (float)
    vocLtf     = 32  ## dst = (dst  < src)  (float)
    vocLef     = 33  ## dst = (dst <= src)  (float)

    # Immediate loads — value is encoded in the *next* bytecode word
    vocLoadi   = 34  ## dst = <next word>  (int immediate)
    vocLoadf   = 35  ## dst = <next word>  (float immediate)

    vocSMov    = 36  ## A move from a value on the stack to a register

    # Memory model (uniforms, buffers, GPU indexing)
    vocLoadUni  = 37  ## dst = uniforms[src]
    vocLoadBuf  = 38  ## dst = ssbo[src][index] (followed by index register byte offset)
    vocStoreBuf = 39  ## ssbo[src][index] = dst (followed by index register byte offset)
    vocLoadAt   = 40  ## dst = src[index] (followed by index register byte offset)
    vocStoreAt  = 41  ## src[index] = dst (followed by index register byte offset)
    vocLoadGI   = 42  ## dst = globalIndex
    vocNoOp     = 43  ## No operation
    vocMaddf    = 44  ## dst = src * rhsReg + addReg; two packed source registers follow
    vocMaddi    = 45  ## Integer dst = src * rhsReg + addReg; two packed source registers follow
    vocAbsi    = 46  ## dst = abs(src), signed integer
    vocAbsf    = 47  ## dst = abs(src), float
    vocAbsu    = 48  ## dst = src, unsigned abs identity
    vocMini    = 49  ## dst = min(dst, src), signed integer
    vocMaxi    = 50  ## dst = max(dst, src), signed integer
    vocMinf    = 51  ## dst = min(dst, src), float
    vocMaxf    = 52  ## dst = max(dst, src), float
    vocMinu    = 53  ## dst = min(dst, src), unsigned integer
    vocMaxu    = 54  ## dst = max(dst, src), unsigned integer
    vocSqrtf   = 55  ## dst = sqrt(src), float
    vocRsqrtf  = 56  ## dst = 1 / sqrt(src), float
    vocAddCi   = 57  ## dst += signed/unsigned immediate (next word)
    vocSubCi   = 58  ## dst -= signed/unsigned immediate
    vocMulCi   = 59  ## dst *= signed/unsigned immediate
    vocAddCf   = 60  ## dst += float immediate
    vocSubCf   = 61  ## dst -= float immediate
    vocMulCf   = 62  ## dst *= float immediate
    vocLoadVertexInput = 63 ## dst = input block[src .. src+size)
    vocLoadFragmentInput = 64 ## dst = interpolated varying block[src .. src+size)
    vocStoreVertexOutput = 65 ## emit vec4 clip-space position
    vocStoreVertexVarying = 66 ## store VM bytes in varying block at src
    vocStoreFragmentOutput = 67 ## emit vec4 fragment color

    vocSinf = 68 ## dst = sin(src), float
    vocCosf = 69 ## dst = cos(src), float

    vocSample2D = 70 ## vocSample2D.16 dstReg, coordReg (next word is the Texture ID)
    vocMmatvec2f = 71 ## vocMmatvec2f dstAndVecReg, matReg, multiply a mat2 by a vec2
    vocMmatvec2i = 72
    vocMmatvec3f = 73
    vocMmatvec3i = 74
    vocMmatvec4f = 75
    vocMmatvec4i = 76 
    vocMmat2f = 77 # Multiplying 2 mat2f
    vocMmat2i = 78
    vocMmat3f = 79
    vocMmat3i = 80
    vocMmat4f = 81
    vocMmat4i = 82
    vocVecAddi = 83 # Vectorized addition for vec/mat + scalar, vocVecAddi.N dst, scalarReg (N is how many element the sacalar apply to)
    vocVecAddf = 84
    vocVecSubi = 85
    vocVecSubf = 86
    vocVecMuli = 87
    vocVecMulf = 88
    vocNormalize = 89 # vocNormalize.N dstReg, srcReg (normalize a vecN)
    vocDot2 = 90 # vocDot2D dstReg, regA, regB, dot product between 2D Vectors (the size field is used for the second register)
    vocDot3 = 91
    vocTranspose2 = 92 # vocTranspose dstReg, srcReg (transpose a 2D matrix and store it in dstReg, the size it can indicate if it's float or int) 
    vocTranspose3 = 93
    vocTranspose4 = 94
    vocInvert2 = 95 # vocInvert dstReg, srcReg (invert a 2D matrix and store it in dstReg)
    vocInvert3 = 96
    vocInvert4 = 97
    vocReflect2 = 98 # vocReflect dst, regB (reflect a 2D vector in `dst` on a normal in `regB` and store it back in `dst`)
    vocReflect3 = 99
    vocPowi = 100 # vocPowi.N dst, val, elevate N int values from `dst` to the power in `val`
    vocPowf = 101
    vocDot4 = 102
    vocVecNegf = 103 ## Negate each float lane in a vector in place
    vocVecNegi = 104 ## Negate each int32 lane in a vector in place
    vocFloorf = 105 ## dst[i] = floor(src[i]), size is scalar/vector lane count
    vocFractf = 106 ## dst[i] = fract(src[i]), size is scalar/vector lane count
    vocStepf = 107 ## dst=step(src,dst), scalar float
    vocSmoothstepf = 108 ## dst=smoothstep(src, nextWord, dst), scalar float
    vocMixf = 109 ## dst=mix(dst, src, nextWord), scalar float
    vocClampf = 110 ## dst=clamp(dst, src, nextWord), scalar float

    vocMovCi = 111 ## dst = next bytecode word interpreted as an integer immediate
    vocMovCf = 112 ## dst = next bytecode word interpreted as a float32 immediate
    vocCross3 = 113 ## dst = cross(dst, src), three float lanes
    vocLengthf = 114 ## dst = length(src), size is source vector lane count
    vocRefractf = 115 ## dst=incident, src=normal; size is lane count; eta register follows
    vocSampleLod = 116 ## dst=vec4, src=uv; packed texture ID and LOD register follows
    vocTan = 117 ## dst = tan(src), scalar float
    vocAtan2f = 118 ## dst = atan(dst, src), scalar float
    vocFaceforward = 119 ## dst=N, src=I; Nref register follows
    vocMatrixCompMult = 120 ## dst[i] *= src[i]; size is matrix float lane count
    vocAsin = 122 ## dst = asin(src), scalar float
    vocAcos = 123 ## dst = acos(src), scalar float
    vocAtan = 124 ## dst = atan(src), scalar float
    vocExp = 125 ## dst = exp(src), scalar float
    vocLog = 126 ## dst = log(src), scalar float
    vocExp2 = 127 ## dst = exp2(src), scalar float
    vocLog2 = 128 ## dst = log2(src), scalar float
    vocCeil = 129 ## dst = ceil(src), scalar float
    vocTrunc = 130 ## dst = trunc(src), scalar float
    vocRound = 131 ## dst = round(src), scalar float
    vocSign = 132 ## dst = sign(src), scalar float
    vocRadians = 133 ## dst = radians(src), scalar float
    vocDegrees = 134 ## dst = degrees(src), scalar float
    vocSinh = 135 ## dst = sinh(src), scalar float
    vocCosh = 136 ## dst = cosh(src), scalar float
    vocTanh = 137 ## dst = tanh(src), scalar float
    vocAsinh = 138 ## dst = asinh(src), scalar float
    vocAcosh = 139 ## dst = acosh(src), scalar float
    vocAtanh = 140 ## dst = atanh(src), scalar float
    vocModf = 142 ## dst = mod(dst, src), scalar float
    vocConvInt32ToUInt32 = 143 ## i32 -> u32
    vocConvInt32ToFloat32 = 144 ## i32 -> f32
    vocConvInt32ToBool = 145 ## i32 -> bool
    vocConvUInt32ToInt32 = 146 ## u32 -> i32
    vocConvUInt32ToFloat32 = 147 ## u32 -> f32
    vocConvUInt32ToBool = 148 ## u32 -> bool
    vocConvFloat32ToBool = 149 ## f32 -> bool
    vocConvBoolToInt32 = 150 ## bool -> i32
    vocConvBoolToUInt32 = 151 ## bool -> u32
    vocConvBoolToFloat32 = 152 ## bool -> f32
    vocDet2 = 153 ## dst = determinant(mat2(src))
    vocDet3 = 154 ## dst = determinant(mat3(src))
    vocDet4 = 155 ## dst = determinant(mat4(src))

    # Typed-width lane arithmetic (size = lane count)
    vocAddi8  = 156 ## dst[lane] += src[lane] (int8)
    vocAddi16 = 157 ## dst[lane] += src[lane] (int16)
    vocAddi64 = 158 ## dst[lane] += src[lane] (int64)
    vocSubi8  = 159 ## dst[lane] -= src[lane] (int8)
    vocSubi16 = 160 ## dst[lane] -= src[lane] (int16)
    vocSubi64 = 161 ## dst[lane] -= src[lane] (int64)
    vocMuli8  = 162 ## dst[lane] *= src[lane] (int8)
    vocMuli16 = 163 ## dst[lane] *= src[lane] (int16)
    vocMuli64 = 164 ## dst[lane] *= src[lane] (int64)
    vocDivi8  = 165 ## dst[lane] /= src[lane] (int8)
    vocDivi16 = 166 ## dst[lane] /= src[lane] (int16)
    vocDivi64 = 167 ## dst[lane] /= src[lane] (int64)
    vocMod8   = 168 ## dst[lane] %= src[lane] (int8)
    vocMod16  = 169 ## dst[lane] %= src[lane] (int16)
    vocMod64  = 170 ## dst[lane] %= src[lane] (int64)
    vocAddf16 = 171 ## dst[lane] += src[lane] (float16)
    vocAddf64 = 172 ## dst[lane] += src[lane] (float64)
    vocSubf16 = 173 ## dst[lane] -= src[lane] (float16)
    vocSubf64 = 174 ## dst[lane] -= src[lane] (float64)
    vocMulf16 = 175 ## dst[lane] *= src[lane] (float16)
    vocMulf64 = 176 ## dst[lane] *= src[lane] (float64)
    vocDivf16 = 177 ## dst[lane] /= src[lane] (float16)
    vocDivf64 = 178 ## dst[lane] /= src[lane] (float64)
    vocLtu    = 179 ## dst = (dst < src), unsigned integer
    vocLeu    = 180 ## dst = (dst <= src), unsigned integer
    vocConvInt = 181 ## signed integer width conversion; size packs source/target byte widths
    vocConvIntToFloat = 182 ## signed integer to float; size packs source/target byte widths
    vocConvUIntToFloat = 183 ## unsigned integer to float; size packs source/target byte widths
    vocConvFloatToInt = 184 ## float to signed integer; size packs source/target byte widths
    vocConvFloatToUInt = 185 ## float to unsigned integer; size packs source/target byte widths
    vocConvFloat = 186 ## float width conversion; size packs source/target byte widths
    vocConvIntToBool = 187 ## signed integer to bool; size packs source/target byte widths
    vocConvUIntToBool = 188 ## unsigned integer to bool; size packs source/target byte widths
    vocConvFloatToBool = 189 ## float to bool; size packs source/target byte widths

func packConversionSize*(sourceSize, targetSize: int): int {.inline.} =
  (sourceSize shl 4) or targetSize

func conversionSourceSize*(size: int): int {.inline.} =
  (size shr 4) and 0xF

func conversionTargetSize*(size: int): int {.inline.} =
  size and 0xF
