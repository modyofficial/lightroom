from PIL import Image
import os

src = r"D:\claud code\lightroom-project\Gemini_Generated_Image_8a3a400717c9008f.jpeg"
res_dir = r"D:\claud code\lightroom-project\app\src\main\res"

# Android mipmap densities: (folder, size)
densities = [
    ("mipmap-mdpi", 48),
    ("mipmap-hdpi", 72),
    ("mipmap-xhdpi", 96),
    ("mipmap-xxhdpi", 144),
    ("mipmap-xxxhdpi", 192),
]

img = Image.open(src).convert("RGBA")

for folder, size in densities:
    folder_path = os.path.join(res_dir, folder)
    os.makedirs(folder_path, exist_ok=True)

    # Resize with high-quality Lanczos resampling
    resized = img.resize((size, size), Image.LANCZOS)

    # Save ic_launcher.png
    resized.save(os.path.join(folder_path, "ic_launcher.png"), "PNG")

    # Create round version with circular mask
    mask = Image.new("L", (size, size), 0)
    from PIL import ImageDraw
    draw = ImageDraw.Draw(mask)
    draw.ellipse((0, 0, size - 1, size - 1), fill=255)

    round_img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    round_img.paste(resized, (0, 0), mask)

    round_img.save(os.path.join(folder_path, "ic_launcher_round.png"), "PNG")

    print(f"Created {folder}/ic_launcher.png and ic_launcher_round.png ({size}x{size})")

print("\nAll mipmap icons created successfully!")
