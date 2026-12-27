import { image } from '@kit.ImageKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';

// ───────────────── 证明导出：图片 / 单页 PDF ─────────────────
// A4 单页 PDF（JPEG/DCTDecode 嵌进去）。文件由系统文件选择器落盘，用户自己选位置。

const A4_W: number = 595;   // A4 宽，pt
const A4_H: number = 842;   // A4 高，pt

async function saveBytes(ctx: common.Context, fileName: string, data: ArrayBuffer): Promise<string> {
  const p: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
  const opt: picker.DocumentSaveOptions = { newFileNames: [fileName] };
  const uris: string[] = await p.save(opt);
  if (uris === undefined || uris.length === 0) {
    return '';
  }
  const f: fileIo.File = fileIo.openSync(uris[0],
    fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
  try {
    fileIo.writeSync(f.fd, data);
  } finally {
    fileIo.closeSync(f.fd);
  }
  return uris[0];
}

// 把快照存成 PNG 图片
export async function exportImage(ctx: common.Context, pm: image.PixelMap,
  fileName: string): Promise<string> {
  const packer: image.ImagePacker = image.createImagePacker();
  const opt: image.PackingOption = { format: 'image/png', quality: 100 };
  const buf: ArrayBuffer = await packer.packing(pm, opt);
  packer.release();
  return saveBytes(ctx, fileName, buf);
}

// 把快照存成单页 A4 PDF
export async function exportPdf(ctx: common.Context, pm: image.PixelMap,
  fileName: string): Promise<string> {
  const info: image.ImageInfo = pm.getImageInfoSync();
  const packer: image.ImagePacker = image.createImagePacker();
  const opt: image.PackingOption = { format: 'image/jpeg', quality: 95 };
  const jpeg: ArrayBuffer = await packer.packing(pm, opt);
  packer.release();
  const pdf: Uint8Array = buildPdf(jpeg, info.size.width, info.size.height);
  return saveBytes(ctx, fileName, pdf.buffer as ArrayBuffer);
}

// 手写一个最小可用的 PDF：1 个页面 + 1 个 DCTDecode 图像对象铺满 A4。
function buildPdf(jpeg: ArrayBuffer, imgW: number, imgH: number): Uint8Array {
  const enc: util.TextEncoder = new util.TextEncoder();
  const chunks: Uint8Array[] = [];
  let pos: number = 0;

  const addBytes = (u: Uint8Array): void => {
    chunks.push(u);
    pos += u.length;
  };
  const addText = (s: string): void => {
    addBytes(enc.encodeInto(s));
  };

  const offsets: number[] = [0, 0, 0, 0, 0, 0];

  addText('%PDF-1.4\n');
  offsets[1] = pos;
  addText('1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n');
  offsets[2] = pos;
  addText('2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n');
  offsets[3] = pos;
  addText('3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' + A4_W + ' ' + A4_H +
    '] /Resources << /XObject << /Im1 4 0 R >> >> /Contents 5 0 R >>\nendobj\n');
  offsets[4] = pos;
  addText('4 0 obj\n<< /Type /XObject /Subtype /Image /Width ' + imgW + ' /Height ' + imgH +
    ' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ' +
    jpeg.byteLength + ' >>\nstream\n');
  addBytes(new Uint8Array(jpeg));
  addText('\nendstream\nendobj\n');

  const content: string = 'q ' + A4_W + ' 0 0 ' + A4_H + ' 0 0 cm /Im1 Do Q\n';
  offsets[5] = pos;
  addText('5 0 obj\n<< /Length ' + content.length + ' >>\nstream\n' + content +
    'endstream\nendobj\n');

  const xref: number = pos;
  addText('xref\n0 6\n0000000000 65535 f \n');
  for (let i: number = 1; i <= 5; i++) {
    const off: string = offsets[i].toString();
    let pad: string = off;
    while (pad.length < 10) {
      pad = '0' + pad;
    }
    addText(pad + ' 00000 n \n');
  }
  addText('trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n' + xref + '\n%%EOF\n');

  const out: Uint8Array = new Uint8Array(pos);
  let at: number = 0;
  for (let i: number = 0; i < chunks.length; i++) {
    out.set(chunks[i], at);
    at += chunks[i].length;
  }
  return out;
}
