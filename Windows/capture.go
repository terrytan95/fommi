package main

import "image"

func cursorAxis(position, hotspot, size, source, target int) (int, int) {
	// Anchor the scaled icon at the input pixel, even when its edge is clipped.
	drawn := max(1, (size*target+source/2)/source)
	return position*target/source - hotspot*drawn/size, drawn
}

// The top-down 32-bit DIB belongs to one session until the next capture or close.
func captureRGBA(pixels []byte, w, h int) image.RGBA {
	for i := 0; i < len(pixels); i += 4 {
		pixels[i], pixels[i+2], pixels[i+3] = pixels[i+2], pixels[i], 255
	}
	return image.RGBA{Pix: pixels, Stride: w * 4, Rect: image.Rect(0, 0, w, h)}
}
