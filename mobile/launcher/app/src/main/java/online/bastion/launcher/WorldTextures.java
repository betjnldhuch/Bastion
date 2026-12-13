package online.bastion.launcher;

import java.io.*;
import java.net.*;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.util.*;
import java.util.zip.*;

final class WorldTextures {
    interface Progress { void show(String message); }
    private static final String BASE="https://github.com/betjnldhuch/Bastion/releases/download/";

    private static InputStream open(String url) throws IOException {
        URLConnection connection=new URL(url).openConnection();
        connection.setConnectTimeout(15000);
        connection.setReadTimeout(60000);
        connection.setUseCaches(false);
        return new BufferedInputStream(connection.getInputStream());
    }
    private static String read(InputStream input,int limit) throws IOException {
        try(InputStream in=input; ByteArrayOutputStream out=new ByteArrayOutputStream()) {
            byte[] buf=new byte[4096];
            int n;
            while ((n=in.read(buf))!=-1) {
                if(out.size()+n>limit) throw new IOException("Слишком большой каталог.");
                out.write(buf,0,n);
            }
            return out.toString("UTF-8").trim();
        }
    }
    private static String hex(byte[] bytes) {
        StringBuilder result=new StringBuilder();
        for(byte b:bytes) result.append(String.format(Locale.ROOT,"%02x",b&255));
        return result.toString();
    }
    private static void publish(File pending,File destination) throws IOException {
        // Both paths are in the same directory. Never expose a partially copied file.
        Files.move(pending.toPath(),destination.toPath(),
                StandardCopyOption.ATOMIC_MOVE,StandardCopyOption.REPLACE_EXISTING);
    }

    static synchronized void sync(File root,File cache,Progress progress) throws Exception {
        if(root==null) throw new IOException("Не найдена папка игры.");
        String[] lines=read(open(BASE+"texture-channel/current.txt"),65536).split("\\r?\\n");
        if(!lines[0].matches("bastion-textures-v1 textures-[0-9a-f]{12}")) throw new IOException("Некорректный каталог.");
        String tag=lines[0].split(" ")[1];
        File tex=new File(root,"SAMP/bastion/tex");
        if(!tex.isDirectory()&&!tex.mkdirs()) throw new IOException("Нет доступа к текстурам.");
        List<String> parts=new ArrayList<>();
        for(String line:lines) if(line.startsWith("android ")) parts.add(line);
        if(parts.isEmpty()) throw new IOException("Нет пакетов для Android.");
        int index=0;
        for(String line:parts) {
            index++;
            String[] f=line.split(" ");
            if(f.length!=4||!f[1].matches("auto-android-[0-9]{2}\\.zip")||!f[2].matches("[0-9a-f]{64}"))
                throw new IOException("Некорректная часть пакета.");
            long size=Long.parseLong(f[3]);
            if(size<=0||size>1073741824L) throw new IOException("Некорректный размер пакета.");
            File marker=new File(tex,"."+f[1]+".ok");
            if(marker.isFile() && read(new FileInputStream(marker),128).equals(f[2])) continue;
            progress.show("Текстуры "+index+"/"+parts.size());
            File temp=File.createTempFile("bastion-world-",".zip",cache);
            try {
                MessageDigest digest=MessageDigest.getInstance("SHA-256");
                long total=0;
                byte[] buf=new byte[65536];
                try(InputStream in=open(BASE+tag+"/"+f[1]); OutputStream out=new FileOutputStream(temp)) {
                    int n;
                    while((n=in.read(buf))!=-1) {
                        total+=n;
                        if(total>size) throw new IOException("Размер загрузки не совпал.");
                        digest.update(buf,0,n); out.write(buf,0,n);
                    }
                }
                if(total!=size||!hex(digest.digest()).equals(f[2])) throw new IOException("Ошибка проверки архива.");
                try(ZipFile zip=new ZipFile(temp)) {
                    if(zip.size()==0) throw new IOException("Пустой пакет текстур.");
                    // After the first replacement the old hash is no longer valid,
                    // even if the server switches back to the previous release.
                    Files.deleteIfExists(marker.toPath());
                    Enumeration<? extends ZipEntry> entries=zip.entries();
                    while(entries.hasMoreElements()) {
                        ZipEntry entry=entries.nextElement();
                        if(!entry.getName().matches("[A-Za-z0-9_#@() '&\\]-]{1,31}\\.btx")||entry.getSize()<16||entry.getSize()>33554432)
                            throw new IOException("Некорректная запись текстуры.");
                        File pending=File.createTempFile("texture-",".tmp",tex);
                        try {
                            try(InputStream in=zip.getInputStream(entry); OutputStream out=new FileOutputStream(pending)) {
                                int n;
                                while((n=in.read(buf))!=-1) out.write(buf,0,n);
                            }
                            if(pending.length()!=entry.getSize())
                                throw new IOException("Не удалось применить "+entry.getName());
                            publish(pending,new File(tex,entry.getName()));
                        } finally { pending.delete(); }
                    }
                }
                File stamp=File.createTempFile("texture-state-",".tmp",tex);
                try {
                    try(OutputStream out=new FileOutputStream(stamp)) { out.write(f[2].getBytes("US-ASCII")); }
                    publish(stamp,marker);
                } finally { stamp.delete(); }
            } finally { temp.delete(); }
        }
    }
}
