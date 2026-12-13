import com.google.zxing.*;
import com.google.zxing.common.*;
import javax.imageio.ImageIO;
import java.awt.image.BufferedImage;
import java.io.File;

public class QrDecode {
    static class Src extends LuminanceSource {
        private final byte[] lum;
        Src(byte[] lum, int w, int h) { super(w, h); this.lum = lum; }
        public byte[] getRow(int y, byte[] row) {
            int w = getWidth();
            if (row == null || row.length < w) row = new byte[w];
            System.arraycopy(lum, y * w, row, 0, w);
            return row;
        }
        public byte[] getMatrix() { return lum; }
    }

    public static void main(String[] a) throws Exception {
        BufferedImage img = ImageIO.read(new File(a[0]));
        int w = img.getWidth(), h = img.getHeight();
        byte[] lum = new byte[w * h];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++) {
                int p = img.getRGB(x, y);
                int r = (p >> 16) & 0xff, g = (p >> 8) & 0xff, b = p & 0xff;
                lum[y * w + x] = (byte) ((r * 299 + g * 587 + b * 114) / 1000);
            }
        System.out.println("SIZE: " + w + "x" + h);
        BinaryBitmap bmp = new BinaryBitmap(new HybridBinarizer(new Src(lum, w, h)));
        try {
            Result r = new MultiFormatReader().decode(bmp, new java.util.EnumMap<>(DecodeHintType.class) {{
                put(DecodeHintType.POSSIBLE_FORMATS, java.util.Arrays.asList(BarcodeFormat.QR_CODE));
                put(DecodeHintType.TRY_HARDER, Boolean.TRUE);
            }});
            System.out.println("DECODED: " + r.getText());
        } catch (NotFoundException e) {
            System.out.println("FAILED: " + e.getMessage());
        }
    }
}