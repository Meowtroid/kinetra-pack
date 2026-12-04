import org.objectweb.asm.*;
import org.objectweb.asm.tree.*;
import java.nio.file.*;
public final class PatchUpdater {
    public static void main(String[] args) throws Exception {
        ClassNode node=new ClassNode();new ClassReader(Files.readAllBytes(Path.of(args[0]))).accept(node,0);
        int patched=0;
        for(MethodNode method:node.methods) {
            boolean check=method.name.equals("hasUnverifiedJars") && method.desc.equals("()Z");
            boolean danger=method.name.equals("showDangerScreen") && method.desc.equals("(Ljava/lang/Object;Ljava/util/Set;)V");
            if(!check && !danger) continue;
            InsnList code=new InsnList(); LabelNode original=new LabelNode();
            code.add(new VarInsnNode(Opcodes.ALOAD,0));
            code.add(new FieldInsnNode(Opcodes.GETFIELD,node.name,"modpackAddresses","Lpl/skidam/automodpack_core/config/Jsons$ModpackAddresses;"));
            code.add(new MethodInsnNode(Opcodes.INVOKESTATIC,"labs/kinetra/updater/KinetraUpdateTrust","allows","(Lpl/skidam/automodpack_core/config/Jsons$ModpackAddresses;)Z",false));
            code.add(new JumpInsnNode(Opcodes.IFEQ,original));
            if(check) { code.add(new InsnNode(Opcodes.ICONST_0));code.add(new InsnNode(Opcodes.IRETURN)); }
            else {
                code.add(new VarInsnNode(Opcodes.ALOAD,0));code.add(new VarInsnNode(Opcodes.ALOAD,2));
                code.add(new MethodInsnNode(Opcodes.INVOKEVIRTUAL,node.name,"startUpdate","(Ljava/util/Set;)V",false));
                code.add(new InsnNode(Opcodes.RETURN));
            }
            code.add(original);code.add(new FrameNode(Opcodes.F_SAME,0,null,0,null));
            method.instructions.insert(code);patched++;
        }
        if(patched!=2) throw new IllegalStateException("Expected exactly two trust gates");
        ClassWriter writer=new ClassWriter(ClassWriter.COMPUTE_MAXS);node.accept(writer);
        Files.write(Path.of(args[1]),writer.toByteArray());
    }
}
