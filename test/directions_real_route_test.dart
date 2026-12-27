import 'package:flutter_test/flutter_test.dart';
import 'package:sitcheck/src/services/directions_service.dart';

// A REAL 398-point polyline returned by the backend for
// Mangaluru -> Hotel Samruddhi. A reference decoder puts every point inside
// lat 12.866..12.915, lng 74.844..74.988. The map drew a line running far
// north of that, so this pins the decoder against real data rather than the
// short documentation vector.
const realPolyline = r"""ghymAwh{gMjAd@bBv@fA~@XRp@Xl@PxAh@nATnAJf@L\XLVDZE|EKhA?NPr@dAb@`Cz@VP^d@^`Af@bANNVJ`@AxAN\HXLf@h@Zr@pAjEd@pAp@tAfBxBbBfBHF|@Vv@RRHbBzA^X~An@jCb@hAVr@ZhBp@nBt@|D|@dAZhBbArAcAhI}GvCsCp@s@f@c@XDnEaD`A_AxByB|@q@tBiAh@]r@m@h@k@h@aAz@qBhC}Jf@eBT_AFg@Py@DMLEB?l@_CrBsInE}Ph@qAVk@n@iAx@qARQpB{B`BuAtA{@tC}ArD{BhCsATGJMBAK_@oAqBq@eBa@uAQuAGaAAmAHkBV{Ab@{Ar@kBp@mCx@}CbEcVzC}O^kAjFsLXc@lAmArAgAp@YfEm@rB]fBWd@WvAwA`@e@d@o@ZYXU~@a@j@Ol@c@l@a@XMn@CtB@fA`@`@Hd@Ct@S~@k@l@Qv@KRMr@w@Zu@D[C_@KOk@a@IIEKA[|AqIF_BCc@gAqEC[@eADmAMqBDk@~@{CFe@@o@O_C@g@B[^uA\aAF[H}@HoDVuE^qCh@mCd@cBhFyObAsD`@_AnBwCTi@Hc@BcEDc@d@yAn@yBr@mCn@mBx@_C^aB\aBPyAVkDHkDCoCOwCYiCi@}Ce@gB_CeIk@cCU_CCq@EwQJkOJyFG}Be@{EEm@Ai@PeGHsBPsIA_CIiFM_Au@aCaAuCYmAi@kDQwBEyA?cCPiDJqAfAoILaBAeBMq@]q@g@o@uAsA]m@cBqES}@KaAK{BOk@[e@cAkAUg@}@eEcLiWMYOq@UcB_@_FG_CAoAYyJEoDOaBe@aEMsCIuDFu@XeAd@_Aj@s@nE}DnCcCdCoBv@_A`@w@^gAbA_Ex@qCHo@JgF?]X}JAeCCeA[wHEaC@y@Bs@PaBZkBdAkFTw@c@e@a@u@_@cBGmAI]mBiEc@wAQo@OcAa@_FKkAGKOEkBCg@MYSoAiAg@KcA?OA_@QMOi@_@_@SWWc@{@c@_Ac@u@WW[K{BUoBe@]S}@s@c@Yg@}@KKc@QgBWcBk@kE{ASOGYGe@Yc@OMe@Uk@EkAD}@C_@ISU_@mAQUe@O]IoDg@qBQ{@@aDXu@JgBJkCRWB_HEmBEUHKLGj@Bh@LbACZe@dBe@hAk@rASTUNm@VeAVc@Pq@@s@IYMYUw@u@kAeAaAi@cBg@{@Qe@Uc@]o@aAg@e@e@Q_@Ce@K[SIMC]Fc@?}@AQKUa@_@ISHm@DSCMUQ_@Q_A]g@O_AIe@@a@BcBMk@AiASiAc@kE{BmHoDi@Y""";

void main() {
  test('decodes a real route entirely within its expected bounds', () {
    final points = decodePolyline(realPolyline);

    expect(points.length, 398);

    final lats = points.map((p) => p.latitude).toList();
    final lngs = points.map((p) => p.longitude).toList();

    expect(lats.reduce((a, b) => a < b ? a : b), closeTo(12.86643, 1e-4));
    expect(lats.reduce((a, b) => a > b ? a : b), closeTo(12.91412, 1e-4));
    expect(lngs.reduce((a, b) => a < b ? a : b), closeTo(74.84408, 1e-4));
    expect(lngs.reduce((a, b) => a > b ? a : b), closeTo(74.98747, 1e-4));

    expect(points.first.latitude, closeTo(12.91412, 1e-4));
    expect(points.first.longitude, closeTo(74.85596, 1e-4));
    expect(points.last.latitude, closeTo(12.89918, 1e-4));
    expect(points.last.longitude, closeTo(74.98747, 1e-4));
  });
}
