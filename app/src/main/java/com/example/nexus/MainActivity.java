package com.example.nexus;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.annotation.NonNull;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.content.ContextCompat;
import androidx.recyclerview.widget.GridLayoutManager;
import androidx.recyclerview.widget.RecyclerView;

import java.util.ArrayList;
import java.util.List;

public class MainActivity extends AppCompatActivity {

    private static final int PERMISSION_REQUEST_CODE = 1001;
    private RecyclerView photoRecyclerView;
    private PhotoAdapter photoAdapter;
    private List<String> photoPaths;
    private Button btnPickImage;

    private final ActivityResultLauncher<String> requestPermissionLauncher =
            registerForActivityResult(new ActivityResultContracts.RequestPermission(),
                    isGranted -> {
                        if (isGranted) {
                            loadPhotos();
                        } else {
                            Toast.makeText(this, "الأذن مطلوب لعرض الصور", Toast.LENGTH_SHORT).show();
                        }
                    });

    private final ActivityResultLauncher<String> pickImageLauncher =
            registerForActivityResult(new ActivityResultContracts.GetContent(),
                    uri -> {
                        if (uri != null) {
                            photoPaths.add(0, uri.toString());
                            photoAdapter.notifyItemInserted(0);
                            photoRecyclerView.scrollToPosition(0);
                            Toast.makeText(this, "تمت إضافة الصورة", Toast.LENGTH_SHORT).show();
                        }
                    });

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        btnPickImage = findViewById(R.id.btn_pick_image);
        photoRecyclerView = findViewById(R.id.recycler_photos);

        photoPaths = new ArrayList<>();
        photoAdapter = new PhotoAdapter(photoPaths);
        photoRecyclerView.setLayoutManager(new GridLayoutManager(this, 3));
        photoRecyclerView.setAdapter(photoAdapter);

        btnPickImage.setOnClickListener(v -> pickImageLauncher.launch("image/*"));

        loudPhotos();
    }

    private void checkPermissionAndLoad() {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_EXTERNAL_STORAGE)
                == PackageManager.PERMISSION_GRANTED) {
            loadPhotos();
        } else {
            requestPermissionLauncher.launch(Manifest.permission.READ_EXTERNAL_STORAGE);
        }
    }

    private void loadPhotos() {
        //عرض مجموعة placeholder افتراضية إذا لم توجد صور
        if (photoPaths.isEmpty()) {
            photoPaths.add("placeholder://empty");
        }
        photoAdapter.notifyDataSetChanged();
    }

    private static class PhotoAdapter extends RecyclerView.Adapter<PhotoAdapter.ViewHolder> {

        private final List<String> items;

        PhotoAdapter(List<String> items) {
            this.items = items;
        }

        @NonNull
        @Override
        public ViewHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            View view = LayoutInflater.from(parent.getContext())
                    .inflate(R.layout.item_photo, parent, false);
            return new ViewHolder(view);
        }

        @Override
        public void onBindViewHolder(@NonNull ViewHolder holder, int position) {
            holder.bind(items.get(position));
        }

        @Override
        public int getItemCount() {
            return items.size();
        }

        static class ViewHolder extends RecyclerView.ViewHolder {
            final ImageView imageView;
            final TextView textView;

            ViewHolder(@NonNull View itemView) {
                super(itemView);
                imageView = itemView.findViewById(R.id.item_image);
                textView = itemView.findViewById(R.id.item_text);
            }

            void bind(String path) {
                if (path != null && path.startsWith("placeholder://")) {
                    imageView.setImageResource(R.drawable.ic_photo_placeholder);
                    textView.setText("لا توجد صور");
                } else {
                    textView.setText("صورة");
                    imageView.setImageURI(Uri.parse(path));
                    // التحميل الفعلي للصورة يحتاج إلى مكتبة مثل Glide أو Picasso
                }
            }
        }
    }
}
